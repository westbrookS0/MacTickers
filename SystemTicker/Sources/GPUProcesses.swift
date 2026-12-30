import Foundation
import Darwin
import IOKit

/// Work attributed by the GPU driver over a single sampling interval.
/// GPU queues can overlap, so this time is not a fraction of device utilization.
struct GPUProcessRow {
    let pid: Int
    let name: String
    let milliseconds: Double
}

struct GPUProcessFrame {
    let seconds: Double
    let rows: [GPUProcessRow]
}

struct GPUClientSample {
    let pid: Int
    let name: String
    let nanoseconds: UInt64

    static func decode(_ properties: NSDictionary) -> GPUClientSample? {
        guard let owner = properties["IOUserClientCreator"] as? String,
              owner.hasPrefix("pid "), let comma = owner.firstIndex(of: ","),
              let pid = Int32(owner[..<comma].dropFirst(4)), pid > 0,
              let usage = properties["AppUsage"] as? NSArray else { return nil }
        var total: UInt64 = 0
        for item in usage {
            guard let entry = item as? NSDictionary,
                  let count = entry["accumulatedGPUTime"] as? NSNumber,
                  CFGetTypeID(count) != CFBooleanGetTypeID(),
                  let ns = Int64(exactly: count), ns >= 0 else { return nil }
            let added = total.addingReportingOverflow(UInt64(ns))
            guard !added.overflow else { return nil }
            total = added.partialValue
        }
        let name = String(owner[owner.index(after: comma)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        return GPUClientSample(pid: Int(pid), name: name, nanoseconds: total)
    }
}

/// The registry ID identifies a GPU client, not a process. Diff each client
/// before grouping so that exiting clients do not cancel another client's work.
struct GPUProcessDeltas {
    private var previous: [UInt64: GPUClientSample]?
    private var previousTime: Double = 0

    mutating func update(_ clients: [UInt64: GPUClientSample]?, at time: Double) -> GPUProcessFrame? {
        guard let clients, !clients.isEmpty, time.isFinite else {
            previous = nil
            return nil
        }
        defer { previous = clients; previousTime = time }
        let elapsed = time - previousTime
        guard let previous, (0.1...3).contains(elapsed) else { return nil }
        var totals = [Int: Double]()
        var names = [Int: String]()
        var comparable = false
        for (id, current) in clients {
            guard let old = previous[id], old.pid == current.pid,
                  current.nanoseconds >= old.nanoseconds else { continue }
            comparable = true
            let delta = current.nanoseconds - old.nanoseconds
            if delta > 0 {
                totals[current.pid, default: 0] += Double(delta) / 1_000_000
                names[current.pid] = current.name
            }
        }
        guard comparable else { return nil }
        var rows = [GPUProcessRow]()
        for (pid, ms) in totals {
            rows.append(GPUProcessRow(pid: pid, name: names[pid] ?? "", milliseconds: ms))
        }
        rows.sort { left, right in
            if left.milliseconds == right.milliseconds { return left.pid < right.pid }
            return left.milliseconds > right.milliseconds
        }
        return GPUProcessFrame(seconds: elapsed, rows: rows)
    }
}

/// Use on Monitor's serial queue. Only the process basename is retained.
/// No arguments, environment variables, subprocesses, or root access are needed.
final class GPUProcessReader {
    private var service: io_service_t = 0
    private var deltas = GPUProcessDeltas()
    private let origin = ContinuousClock.now

    deinit { releaseService() }

    private func releaseService() {
        if service != 0 { IOObjectRelease(service) }
        service = 0
    }

    private func clients() -> [UInt64: GPUClientSample]? {
        if service == 0 {
            service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
        }
        guard service != 0 else { return nil }
        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(service, kIOServicePlane, &iterator) == KERN_SUCCESS else {
            releaseService()
            return nil
        }
        defer { IOObjectRelease(iterator) }
        var result = [UInt64: GPUClientSample]()
        while true {
            let child = IOIteratorNext(iterator)
            guard child != 0 else { break }
            defer { IOObjectRelease(child) }
            var id: UInt64 = 0
            var raw: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryGetRegistryEntryID(child, &id) == KERN_SUCCESS,
                  IORegistryEntryCreateCFProperties(child, &raw, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let info = raw?.takeRetainedValue(),
                  let sample = GPUClientSample.decode(info as NSDictionary) else { continue }
            result[id] = sample
        }
        guard IOIteratorIsValid(iterator) != 0, !result.isEmpty else {
            releaseService()
            return nil
        }
        return result
    }

    private func displayName(_ row: GPUProcessRow) -> String {
        // IOUserClientCreator commonly truncates at 16 bytes. Try the full
        // executable name for active clients. Sandboxed callers can fall back.
        var buf = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(Int32(row.pid), &buf, UInt32(buf.count))
        let name = length > 0 ? (String(cString: buf) as NSString).lastPathComponent : row.name
        return Self.shortName(name, pid: row.pid)
    }

    static func shortName(_ name: String, pid: Int) -> String {
        let plain = (name as NSString).lastPathComponent.components(separatedBy: .controlCharacters).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        switch plain {
        case "Codex (Aperitif)": return "Codex"
        case "Google Chrome He", "Google Chrome Helper", "Google Chrome Helper (GPU)": return "Google Chrome"
        case "SystemTicker": return "系统行情"
        case "": return "进程 \(pid)"
        default: return String(plain.prefix(96))
        }
    }

    func read() -> GPUProcessFrame? {
        let snapshot = clients()
        let offset = origin.duration(to: .now).components
        let time = Double(offset.seconds) + Double(offset.attoseconds) * 1e-18
        guard let frame = deltas.update(snapshot, at: time) else { return nil }
        return GPUProcessFrame(seconds: frame.seconds, rows: frame.rows.map {
            GPUProcessRow(pid: $0.pid, name: displayName($0), milliseconds: $0.milliseconds)
        })
    }
}
