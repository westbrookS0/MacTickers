import Foundation
import IOKit
import Darwin

enum CPUTemperature {
    // CPU SMC identifiers vary even between chips using the same prefix.
    // Reference: https://github.com/exelban/stats/blob/master/Modules/Sensors/values.swift
    static func keys(for brand: String) -> [String] {
        let words = brand.split(separator:" ")
        guard words.count >= 2, words[0] == "Apple" else { return [] }
        func channels(_ prefix:String, _ suffixes:String) -> [String] {
            suffixes.map { prefix + String($0) }
        }
        switch words[1] {
        case "M1": return channels("Tp0","9T15DHLPXb")
        case "M2": return channels("Tp1","htpl") + channels("Tp0","159DXbfj")
        case "M3": return channels("Te0","5LPS") + channels("Tf0","49ABDE") + channels("Tf4","49ABDE")
        case "M4": return channels("Te0","5S9H") + channels("Tp0","159DVYbe")
        case "M5": return channels("Tp0","048CGKORUXadgjmpuy")
        default: return []
        }
    }
    static let localKeys: [String] = {
        var buf = [CChar](repeating:0,count:256), size = buf.count
        guard sysctlbyname("machdep.cpu.brand_string",&buf,&size,nil,0) == 0 else { return [] }
        return keys(for:String(cString:buf))
    }()
    static func mean(_ readings:[Double?]) -> Double? {
        let valid = readings.compactMap { $0 }.filter { $0.isFinite && $0 > 0 && $0 < 130 }
        return valid.isEmpty ? nil : valid.reduce(0,+) / Double(valid.count)
    }
}

/// Instantaneous DC power in watts. Positive battery power means charging.
struct PowerSample {
    let systemWatts: Double?
    let inputWatts: Double?
    let batteryWatts: Double?

    // IOKit sometimes exposes a negative 32- or 64-bit gauge value as unsigned.
    // Preserve all bits before converting to Double. Reject unrelated sentinels.
    private static func signed(_ number: NSNumber?, limit: Int64) -> Double? {
        guard let number, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let encoding = String(cString: number.objCType)
        if encoding == "f" || encoding == "d" {
            let x = number.doubleValue
            return x.isFinite && abs(x) <= Double(limit) ? x : nil
        }
        var value = number.int64Value
        if value > Int64(Int32.max), value <= Int64(UInt32.max) {
            value = Int64(Int32(bitPattern: UInt32(value)))
        }
        guard (-limit...limit).contains(value) else { return nil }
        return Double(value)
    }

    static func live(load: Double?, adapter: Double?, batteryMilliwatts: Double?,
                     external: Bool?, fallback: PowerSample) -> PowerSample {
        let load = load.flatMap { (0...500).contains($0) ? $0 : nil } ?? fallback.systemWatts
        let input = adapter.flatMap { (0...500).contains($0) ? $0 : nil } ?? fallback.inputWatts
        let battery = batteryMilliwatts.flatMap { value -> Double? in
            guard (-500_000...500_000).contains(value), external != false || value <= 0 else { return nil }
            return value / 1_000
        } ?? fallback.batteryWatts
        return PowerSample(systemWatts:load, inputWatts:external == false ? 0 : input, batteryWatts:battery)
    }

    static func decode(telemetry: [String: Any]?, external: Bool?, charging: Bool?,
                       millivolts: NSNumber?, milliamps: NSNumber?,
                       updatedAt: TimeInterval?, now: TimeInterval) -> PowerSample {
        // The battery state refreshes less often than PowerTelemetryData.
        // Never replay a pre-sleep registry snapshot as fresh power data.
        if let updatedAt, !(-5...180).contains(now - updatedAt) {
            return PowerSample(systemWatts: nil, inputWatts: nil, batteryWatts: nil)
        }
        func watts(_ name: String) -> Double? {
            signed(telemetry?[name] as? NSNumber, limit: 500_000).map { $0 / 1_000 }
        }
        let load = watts("SystemLoad").flatMap { $0 >= 0 ? $0 : nil }
        let input = external == false ? 0.0 : watts("SystemPowerIn").flatMap { $0 >= 0 ? $0 : nil }
        func validBattery(_ watts: Double) -> Bool {
            // The previous charging value can persist briefly after unplugging.
            if watts > 0 && (external == false || charging == false) { return false }
            return abs(watts) <= 500
        }
        var battery = watts("BatteryPower").flatMap { validBattery($0) ? $0 : nil }
        if external == false, let discharge = watts("BatteryDischarge"), discharge < 0 {
            battery = discharge
        }
        if battery == nil, let voltage = signed(millivolts, limit: 60_000), voltage > 0,
           let current = signed(milliamps, limit: 50_000) {
            let measured = voltage * current / 1_000_000
            if validBattery(measured) { battery = measured }
        }
        return PowerSample(systemWatts: load, inputWatts: input, batteryWatts: battery)
    }
}

/// Read on one serial sampling queue. A missing reading is nil, never a made-up 0.
final class HardwareSensors {
    private(set) var cpuC: Double?
    private(set) var chargePercent: Double?
    private(set) var powerState: Double?  // 0 battery, 1 external, 2 charging
    private(set) var systemWatts: Double?
    private(set) var inputWatts: Double?
    private(set) var batteryWatts: Double?
    private var port: io_connect_t = 0
    private var fanCount: Int?
    private var formats: [String: (size: UInt32, type: String)] = [:]
    private var nextOpen: TimeInterval = 0

    deinit { disconnect() }

    func read() -> (fans: [Double]?, batteryC: Double?) {
        connectIfNeeded()
        cpuC = CPUTemperature.mean(CPUTemperature.localKeys.map { smc($0) })
        let fallback = batteryRegistry()
        // The registry can cache a snapshot for tens of seconds. These Apple
        // Silicon SMC keys track actual power independently at sampling time.
        let live = PowerSample.live(load: smc("PSTR"), adapter: smc("PDTR"),
                                    batteryMilliwatts: smc("B0AP"), external: powerState.map { $0 != 0 },
                                    fallback: PowerSample(systemWatts:systemWatts,inputWatts:inputWatts,batteryWatts:batteryWatts))
        systemWatts = live.systemWatts
        inputWatts = live.inputWatts
        batteryWatts = live.batteryWatts
        let battery: Double?
        if let degrees = smc("TB0T"), degrees.isFinite, degrees > 0, degrees < 100 {
            battery = degrees
        } else {
            battery = fallback
        }
        return (fanSpeeds(), battery)
    }

    private func batteryRegistry() -> Double? {
        chargePercent = nil
        powerState = nil
        systemWatts = nil
        inputWatts = nil
        batteryWatts = nil
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        func number(_ key: String) -> NSNumber? {
            IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber
        }
        guard number("BatteryInstalled")?.boolValue != false else { return nil }
        if let charge = number("CurrentCapacity")?.doubleValue,
           let capacity = number("MaxCapacity")?.doubleValue, capacity > 0, (0...capacity).contains(charge) {
            chargePercent = charge * 100 / capacity
        }
        let external = number("ExternalConnected")?.boolValue
        let charging = number("IsCharging")?.boolValue
        if external == false {
            powerState = 0
        } else if charging == true {
            powerState = 2
        } else if external == true {
            powerState = 1
        }
        let telemetry = IORegistryEntryCreateCFProperty(
            service, "PowerTelemetryData" as CFString, kCFAllocatorDefault, 0
        )?.takeRetainedValue() as? [String: Any]
        let power = PowerSample.decode(
            telemetry: telemetry, external: external, charging: charging,
            millivolts: number("Voltage"), milliamps: number("InstantAmperage") ?? number("Amperage"),
            updatedAt: number("UpdateTime")?.doubleValue, now: Date().timeIntervalSince1970
        )
        systemWatts = power.systemWatts
        inputWatts = power.inputWatts
        batteryWatts = power.batteryWatts
        // The AppleSmartBattery Temperature property uses tenths of a kelvin.
        guard let raw = number("Temperature")?.doubleValue else { return nil }
        let celsius = raw / 10 - 273.15
        return (-30...99).contains(celsius) ? celsius : nil
    }

    private func fanSpeeds() -> [Double]? {
        if fanCount == nil, let n = smc("FNum"), (0...10).contains(n), n.rounded() == n {
            fanCount = Int(n)
        }
        guard let count = fanCount else { return nil }
        var speeds = [Double]()
        for index in 0..<count {
            guard let rpm = smc("F\(index)Ac"), (0...20000).contains(rpm) else { return nil }
            speeds.append(rpm)
        }
        return speeds  // [] = hardware explicitly reports no fans
    }

    private func connectIfNeeded() {
        guard port == 0, ProcessInfo.processInfo.systemUptime >= nextOpen else { return }
        nextOpen = ProcessInfo.processInfo.systemUptime + 15
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        if IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS {
            port = connection
        }
    }

    private func disconnect() {
        if port != 0 { IOServiceClose(port) }
        port = 0
        formats.removeAll()
        fanCount = nil
    }

    // AppleSMC's 80-byte user-client packet. Only key information (9) and
    // value reads (5) are requested. There is no fan-control path.
    private enum Request: UInt8 { case info = 9, read = 5 }

    private func packet(_ key: String, _ request: Request, size: UInt32 = 0) -> [UInt8]? {
        guard port != 0, key.utf8.count == 4 else { return nil }
        let code = key.utf8.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        var input = [UInt8](repeating: 0, count: 80)
        var output = [UInt8](repeating: 0, count: 80)
        input.withUnsafeMutableBytes {
            $0.storeBytes(of: code, as: UInt32.self)
            $0.storeBytes(of: size, toByteOffset: 28, as: UInt32.self)
        }
        input[42] = request.rawValue
        var n = 80
        let result = input.withUnsafeBytes { i in
            output.withUnsafeMutableBytes { o in
                IOConnectCallStructMethod(port, 2, i.baseAddress, 80, o.baseAddress, &n)
            }
        }
        guard result == KERN_SUCCESS, n == 80 else {
            disconnect()
            return nil
        }
        guard output[40] == 0 else { return nil }
        return output
    }

    private func smc(_ key: String) -> Double? {
        if formats[key] == nil {
            guard let info = packet(key, .info) else { return nil }
            let size = info.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 28, as: UInt32.self) }
            guard (1...32).contains(size) else { return nil }
            let type = String(decoding: info[32...35].reversed(), as: UTF8.self)
            formats[key] = (size, type)
        }
        guard let format = formats[key], let data = packet(key, .read, size: format.size) else { return nil }
        let be16 = (UInt16(data[48]) << 8) | UInt16(data[49])
        switch (format.type, format.size) {
        case ("flt ", 4): return data.withUnsafeBytes { Double($0.loadUnaligned(fromByteOffset: 48, as: Float.self)) }
        case ("si32", 4) where key == "B0AP":
            return data.withUnsafeBytes { Double(Int32(littleEndian:$0.loadUnaligned(fromByteOffset:48,as:Int32.self))) }
        case ("ui8 ", 1): return Double(data[48])
        case ("fpe2", 2): return Double(be16) / 4
        case ("sp78", 2): return Double(Int16(bitPattern: be16)) / 256
        default: return nil
        }
    }
}
