import Foundation

// The rates share the same wall-clock interval. GPU client time can overlap,
// so these values are not scaled to the device utilization counter.
struct GPURank: Codable {
    struct Entry: Codable {
        let pid: Int
        let name: String
        let rate: Double     // milliseconds of GPU time per wall-clock second
        let task: PythonTask?
        init(_ pid: Int, _ name: String, _ rate: Double, task: PythonTask? = nil) {
            self.pid = pid
            self.name = name
            self.rate = rate
            self.task = task
        }
        init(from decoder: Decoder) throws {
            var row = try decoder.unkeyedContainer()
            pid = try row.decode(Int.self)
            name = try row.decode(String.self)
            rate = try row.decode(Double.self)
            task = row.isAtEnd ? nil : try row.decodeIfPresent(PythonTask.self)
        }
        func encode(to encoder: Encoder) throws {
            var row = encoder.unkeyedContainer()
            try row.encode(pid)
            try row.encode(name)
            try row.encode(rate)
            if let task { try row.encode(task) }
        }
        var values: [Any] {
            var row:[Any]=[pid,name,rate]
            if let task { row.append(task.json) }
            return row
        }
    }
    let seconds: Double
    let rows: [Entry]
    var json: [String: Any] { ["seconds":seconds, "rows":rows.map(\.values)] }
    func encoded() -> Data? { try? JSONEncoder().encode(self) }
    static func decoded(_ data: Data) -> GPURank? { try? JSONDecoder().decode(Self.self, from:data) }
}

struct GPURankWindow {
    private var frames = [(GPUProcessFrame, [Int:PythonTask])]()
    private var lastTime: Int64?
    private struct ProcessKey: Hashable {
        let pid: Int
        let name: String
        let task: PythonTask?
    }
    mutating func append(_ frame: GPUProcessFrame?, at t: Int64, tasks: [Int:PythonTask] = [:]) -> GPURank? {
        // Never carry a rate across a pause, unavailable counter or clock jump.
        if let lastTime, t - lastTime != 1 { frames.removeAll() }
        lastTime = t
        guard let frame, frame.seconds.isFinite, frame.seconds > 0, frame.seconds <= 2.5 else {
            frames.removeAll()
            return nil
        }
        frames.append((frame,tasks))
        if frames.count > 3 { frames.removeFirst() }
        var totals = [ProcessKey:Double]()
        var seconds = 0.0
        for (sample,labels) in frames {
            seconds += sample.seconds
            for row in sample.rows where row.pid > 0 && row.milliseconds.isFinite && row.milliseconds > 0 {
                let key = ProcessKey(pid:row.pid, name:row.name,task:labels[row.pid])
                totals[key,default:0] += row.milliseconds
            }
        }
        // Six decimals preserve nanosecond-sized increments without storing
        // unnecessary floating-point digits for every process every second.
        let entries: [GPURank.Entry] = totals.compactMap { key, amount in
            let rate = (amount / seconds * 1e6).rounded() / 1e6
            guard rate.isFinite && rate > 0 else { return nil }
            return GPURank.Entry(key.pid,key.name,rate,task:key.task)
        }.sorted { lhs,rhs in
            if lhs.rate != rhs.rate { return lhs.rate > rhs.rate }
            if lhs.pid != rhs.pid { return lhs.pid < rhs.pid }
            return lhs.name < rhs.name
        }
        return GPURank(seconds:(seconds * 1000).rounded() / 1000,rows:entries)
    }
}
