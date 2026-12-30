import Foundation
import Darwin

/// A single logical core running full-time is 100%. A process may use many cores.
/// Footprint is the current physical memory charge in bytes, including compressed
/// memory attributed to the task by macOS, not its virtual address-space size.
struct SystemProcessRow {
    let pid: Int
    let name: String
    let cpuPercent: Double?
    let footprint: UInt64?
    var task: PythonTask? = nil
    var powerWatts: Double? = nil
}

struct SystemProcessFrame {
    let seconds: Double
    let rows: [SystemProcessRow]
}

struct ProcessCounters {
    let start: UInt64
    let image: UUID
    let name: String
    let user: UInt64
    let system: UInt64
    let footprint: UInt64?
    var energyNJ: UInt64? = nil
}

struct SystemProcessWindow {
    private struct Snapshot {
        let time: UInt64
        let counters: [Int32: ProcessCounters]
    }
    private var history: [Snapshot] = []
    private let secondsPerTick: Double
    private let cores: Int

    init(secondsPerTick: Double, cores: Int) {
        self.secondsPerTick = secondsPerTick
        self.cores = max(cores, 1)
    }

    func cachedName(pid: Int32, start: UInt64, image: UUID) -> String? {
        guard let entry = history.last?.counters[pid],
              entry.start == start, entry.image == image else { return nil }
        return entry.name
    }

    // Both proc_pid_rusage CPU counters and the Mach clock use the same units.
    // Difference before converting to Double to preserve short increments even
    // after a long uptime. Only compare consecutive observations of one task.
    mutating func update(_ records: [Int32:ProcessCounters]?, at time: UInt64) -> SystemProcessFrame? {
        guard let records, !records.isEmpty, secondsPerTick.isFinite, secondsPerTick > 0 else {
            history.removeAll()
            return nil
        }
        if let previous = history.last {
            let dt = time > previous.time ? Double(time - previous.time) * secondsPerTick : 0
            if !(0.1...2.5).contains(dt) { history.removeAll() }
        }
        let seconds = history.first.map { Double(time - $0.time) * secondsPerTick } ?? 0
        var rows = [SystemProcessRow]()
        rows.reserveCapacity(records.count)
        for (pid, record) in records {
            var base = record, baseTime = time
            var energyBase = record.energyNJ, energyTime = time
            for snapshot in history.reversed() {
                guard let prior = snapshot.counters[pid],
                      prior.start == record.start, prior.image == record.image,
                      prior.user <= base.user, prior.system <= base.system else { break }
                // A missing or reset energy counter breaks only its own window.
                if energyTime == baseTime, let energy = energyBase,
                   let earlier = prior.energyNJ, earlier <= energy {
                    energyBase = earlier
                    energyTime = snapshot.time
                }
                base = prior
                baseTime = snapshot.time
            }
            var percent: Double?
            if time > baseTime {
                let busy = Double(record.user - base.user) + Double(record.system - base.system)
                let measured = busy * 100 / Double(time - baseTime)
                // Independent samples are not atomic. Allow small scheduling skew
                // but never present corrupted counters as an impossible spike.
                let full = Double(cores) * 100
                if measured <= full * 1.10 { percent = min(full, measured) }
            }
            var watts: Double?
            if time > energyTime, let end = record.energyNJ, let start = energyBase {
                let elapsed = Double(time - energyTime) * secondsPerTick
                let power = Double(end - start) * 1e-9 / elapsed
                if power.isFinite && power <= 1000 { watts = power }
            }
            rows.append(SystemProcessRow(pid:Int(pid), name:record.name,
                                         cpuPercent:percent, footprint:record.footprint, powerWatts:watts))
        }
        history.append(Snapshot(time:time, counters:records))
        if history.count > 3 { history.removeFirst() }
        return SystemProcessFrame(seconds:seconds, rows:rows)
    }
}

/// The sampler only adds script and project labels to readable Python processes.
/// The resolver never passes command-line switches or source code to the UI.
final class SystemProcessReader {
    private var window: SystemProcessWindow
    private var python: PythonTaskResolver?
    private var pids = [Int32](repeating:0, count:1024)

    init(identifyPython: Bool = false) {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        let secondsPerTick = Double(info.numer) / Double(info.denom) * 1e-9
        window = SystemProcessWindow(secondsPerTick:secondsPerTick, cores:ProcessInfo.processInfo.processorCount)
        setIdentifyPython(identifyPython)
    }

    func setIdentifyPython(_ enabled: Bool) {
        // Discard the resolver and its label cache when the user opts out.
        python = enabled ? PythonTaskResolver() : nil
    }

    var identifiesPython: Bool { python != nil }

    private func enumerate() -> Int? {
        // proc_listallpids takes bytes but returns a count of process IDs.
        while true {
            let bytes = Int32(pids.count * MemoryLayout<Int32>.stride)
            let count = Int(proc_listallpids(&pids, bytes))
            guard count > 0 else { return nil }
            if count < pids.count { return count }
            guard pids.count < 131072 else { return nil }
            pids = [Int32](repeating:0, count:pids.count*2)
        }
    }

    static func counters(_ pid: Int32) -> rusage_info_v6? {
        var info = rusage_info_v6()
        let rc = withUnsafeMutablePointer(to:&info) { ptr in
            ptr.withMemoryRebound(to:rusage_info_t?.self,capacity:1) {
                let result = proc_pid_rusage(pid, RUSAGE_INFO_V6, $0)
                // V0 is a prefix of V6. Keep CPU and RAM on older kernels.
                if result != 0 && (errno == EINVAL || errno == ENOTSUP) {
                    return proc_pid_rusage(pid, RUSAGE_INFO_V0, $0)
                }
                return result
            }
        }
        guard rc == 0, info.ri_proc_exit_abstime == 0 else { return nil }
        return info
    }

    static func shortName(_ value: String, pid: Int32) -> String {
        let name = (value as NSString).lastPathComponent
            .components(separatedBy:.controlCharacters).joined(separator:" ")
            .trimmingCharacters(in:.whitespacesAndNewlines)
        switch name {
        case "SystemTicker": return "系统行情"
        case "Codex (Aperitif)": return "Codex"
        case "": return "进程 \(pid)"
        default: return String(name.prefix(120))
        }
    }

    private func executable(_ pid: Int32) -> String {
        var buffer = [CChar](repeating:0, count:4096)
        let capacity = UInt32(buffer.count)
        if proc_pidpath(pid,&buffer,capacity) > 0 || proc_name(pid,&buffer,capacity) > 0 {
            return Self.shortName(String(cString:buffer),pid:pid)
        }
        return "进程 \(pid)"
    }

    func read() -> SystemProcessFrame? {
        guard let count = enumerate() else { return window.update(nil, at:0) }
        // Continuous time includes system sleep. A long gap discards the CPU
        // baseline even if no wake notification reached the application.
        let time = mach_continuous_time()
        var records = [Int32:ProcessCounters]()
        records.reserveCapacity(count)
        for pid in pids.prefix(count) where pid > 0 {
            guard let info = Self.counters(pid) else { continue }
            let start = info.ri_proc_start_abstime
            let image = UUID(uuid:info.ri_uuid)
            let name = window.cachedName(pid:pid,start:start,image:image) ?? executable(pid)
            records[pid] = ProcessCounters(start:start, image:image, name:name,
                                           user:info.ri_user_time, system:info.ri_system_time,
                                           footprint:info.ri_phys_footprint == UInt64.max ? nil : info.ri_phys_footprint,
                                           energyNJ:info.ri_energy_nj == 0 || info.ri_energy_nj == .max ? nil : info.ri_energy_nj)
        }
        guard let frame=window.update(records, at:time) else { return nil }
        guard let labels = python?.resolve(records), !labels.isEmpty else { return frame }
        var rows=frame.rows
        for i in rows.indices { rows[i].task=labels[Int32(rows[i].pid)] }
        return SystemProcessFrame(seconds:frame.seconds,rows:rows)
    }
}
