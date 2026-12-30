import Foundation

@main
struct TestPower {
    static func main() {
        let keys = CPUTemperature.keys(for:"Apple M2 Pro")
        precondition(keys == ["Tp1h","Tp1t","Tp1p","Tp1l","Tp01","Tp05","Tp09","Tp0D","Tp0X","Tp0b","Tp0f","Tp0j"])
        precondition(CPUTemperature.keys(for:"Apple M20").isEmpty)
        precondition(CPUTemperature.keys(for:"Unknown").isEmpty)
        precondition(CPUTemperature.mean([nil,0,-1,130,255,.infinity,.nan]) == nil)
        precondition(CPUTemperature.mean([99.5,101.5,0,.nan,nil]) == 100.5)
        print("CPU temperature passed: chip keys, valid readings, missing and three digits")
        func sample(_ data: [String: Any]? = nil, external: Bool? = nil, charging: Bool? = nil,
                    voltage: NSNumber? = nil, current: NSNumber? = nil, age: Double? = nil) -> PowerSample {
            PowerSample.decode(telemetry: data, external: external, charging: charging,
                               millivolts: voltage, milliamps: current, updatedAt: age.map { 1_000 - $0 }, now: 1_000)
        }
        let charging = sample(["SystemLoad": 59973, "SystemPowerIn": 86163, "BatteryPower": 26190],
                              external: true, charging: true, voltage: 11661, current: 2246, age: 3)
        precondition(charging.systemWatts == 59.973 && charging.inputWatts == 86.163 && charging.batteryWatts == 26.190)
        let signed64 = NSNumber(value: UInt64(bitPattern: -21875))
        let signed32 = NSNumber(value: UInt32(bitPattern: -21875))
        for raw in [signed64, signed32, NSNumber(value: -21875)] {
            let battery = sample(["BatteryPower": raw, "SystemPowerIn": 86163, "SystemLoad": 21875],
                                 external: false, charging: false)
            precondition(battery.batteryWatts == -21.875 && battery.inputWatts == 0 && battery.systemWatts == 21.875)
        }
        let zero = sample(["SystemLoad": 0, "SystemPowerIn": 0, "BatteryPower": 0],
                          external: true, charging: false, voltage: 12000, current: -2000)
        precondition(zero.systemWatts == 0 && zero.inputWatts == 0 && zero.batteryWatts == 0)
        let missing = sample(["Watts": 140, "WallEnergyEstimate": 4000, "AccumulatedSystemLoad": 32741])
        precondition(missing.systemWatts == nil && missing.batteryWatts == nil && missing.inputWatts == nil)
        let empty = sample()
        precondition(empty.systemWatts == nil && empty.inputWatts == nil && empty.batteryWatts == nil)
        let unplugged = sample(["BatteryPower": 23000], external: false, charging: true, voltage: 12000,
                               current: NSNumber(value: UInt64(bitPattern: -2500)))
        precondition(unplugged.inputWatts == 0 && unplugged.batteryWatts == -30 && unplugged.systemWatts == nil)
        precondition(sample(external: true, charging: true, voltage: 12000, current: 2500).batteryWatts == 30)
        precondition(sample(external: true, charging: false, voltage: 12000, current: -200).batteryWatts == -2.4)
        precondition(sample(external: false, voltage: 12000, current: 0).batteryWatts == 0)
        precondition(sample(external: false, voltage: 12000, current: 1000).batteryWatts == nil)
        let absurd = sample(["SystemLoad": -12, "SystemPowerIn": NSNumber(value: UInt64.max),
                             "BatteryPower": NSNumber(value: Int64.min)])
        precondition(absurd.systemWatts == nil && absurd.inputWatts == nil && absurd.batteryWatts == nil)
        let invalid = sample(["SystemLoad": true, "SystemPowerIn": Double.nan, "BatteryPower": "30"])
        precondition(invalid.systemWatts == nil && invalid.inputWatts == nil && invalid.batteryWatts == nil)
        for age in [181.0, -30.0] {
            let stale = sample(["SystemLoad": 4000, "SystemPowerIn": 4000, "BatteryPower": 0],
                               external: true, voltage: 12000, current: -500, age: age)
            precondition(stale.systemWatts == nil && stale.inputWatts == nil && stale.batteryWatts == nil)
        }
        let live = PowerSample.live(load:46.22,adapter:86.07,batteryMilliwatts:39509,external:true,fallback:charging)
        precondition(live.systemWatts == 46.22 && live.inputWatts == 86.07 && live.batteryWatts == 39.509)
        let onBattery = PowerSample.live(load:24.0,adapter:86.07,batteryMilliwatts:-24013,external:false,fallback:empty)
        precondition(onBattery.inputWatts == 0 && onBattery.batteryWatts == -24.013)
        let bad = PowerSample.live(load: .nan,adapter:-1,batteryMilliwatts: .infinity,external:true,fallback:charging)
        precondition(bad.inputWatts == charging.inputWatts && bad.systemWatts == charging.systemWatts && bad.batteryWatts == charging.batteryWatts)
        precondition(sample(["BatteryDischarge": signed64], external:false).batteryWatts == -21.875)
        print("Power passed: units, sign, unplug, zero, missing, fallback, invalid and stale data")
    }
}
