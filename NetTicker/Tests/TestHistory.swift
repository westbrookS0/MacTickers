import Foundation

@main enum HistoryChecks {
    static func expect(_ condition: Bool, _ message: String) {
        guard condition else { fatalError(message) }
    }

    static func main() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("session/history.sqlite")
        let day: Int64 = 1_704_067_200
        let eightDays: Int64 = 8 * 86400
        do {
            let h = try History(url: url)
            expect(try h.buckets(since: day, until: day + 90, step: 60).isEmpty, "empty database")
            try h.append(time: day - 1, rx: 5, tx: 3, duration: 1)
            try h.append(time: day, rx: 10_000, tx: 8_000, duration: 1)
            try h.append(time: day + 1, rx: 120, tx: 500, duration: 0.5)
            try h.append(time: day, rx: 90, tx: 30, duration: 1.5)
            try h.append(time: day + 120, rx: 0, tx: 0, duration: 1)
            let s = try h.stats(since: day, until: day + 120)
            expect(s.rx == 210 && s.tx == 530 && s.rxPeak == 240 && s.txPeak == 1000 && s.duration == 2,
                   "day bounds, duplicate peak, duration")
            let rows = try h.buckets(since: day, until: day + 180, step: 60)
            expect(rows == [[Double(day),105,265,240,1000,2],[Double(day+120),0,0,0,0,1]],
                   "missing minute vs. idle minute, weighted averages")
            let raw = try h.buckets(since: day + 1, until: day + 121, step: 60)
            expect(raw == [[Double(day+1),240,1000,240,1000,0.5],[Double(day+61),0,0,0,0,1]],
                   "buckets aligned to custom since")
            expect(try h.stats(since: day - 10, until: day).rx == 5, "midnight split")
            do {
                try h.append(time: day + 5, rx: 1, tx: 1, duration: 0)
                fatalError("invalid duration accepted")
            } catch {}
            do {
                _ = try h.buckets(since: day, until: day + 60, step: 0)
                fatalError("zero step accepted")
            } catch {}
        }
        do {
            let h = try History(url: url)
            expect(try h.stats(since: day, until: day + 1).rx == 90, "disk persistence")
            try h.append(time: day + eightDays, rx: 60, tx: 20, duration: 1)
            let history = try h.stats(since: day - 60, until: day + 180)
            expect(history.rx == 120 && history.tx == 500 && history.duration == 1.5,
                   "partial expiration of first minute")
            try h.append(time: day + 2 * eightDays, rx: 30, tx: 20, duration: 1)
            expect(try h.buckets(since: day - 60, until: day + 2 * eightDays, step: 60).isEmpty,
                   "expiration after long hiatus")
        }
        print("History correctness checks passed.")
        let h = try History(url: directory.appendingPathComponent("benchmark.sqlite"))
        let start = ProcessInfo.processInfo.systemUptime
        for t in day ..< (day + 86_400) {
            try h.append(time: t, rx: 12_345, tx: 678, duration: 1)
        }
        let readStart = ProcessInfo.processInfo.systemUptime
        for _ in 0..<100 {
            let stats = try h.stats(since: day, until: day + 86_400)
            expect(stats.rx == 12_345 * 86_400 && stats.duration == 86_400, "full-day total")
            let bins = try h.buckets(since: day, until: day + 86_400, step: 60)
            expect(bins.count == 1440 && bins[1439][1] == 12_345, "full-day bins")
        }
        let end = ProcessInfo.processInfo.systemUptime
        print(String(format: "86,400 WAL writes %.3f s. Mean full day stats + 1,440 minute bins %.3f ms.",
                     readStart - start, (end - readStart) * 10))
    }
}
