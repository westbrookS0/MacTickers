import Foundation

// Run on a connected Mac. No test data are written into the app's real directory.
@main enum MonitorChecks {
    typealias Packet = [String: Any]
    final class Stream {
        private let lock = NSCondition()
        private var events: [Packet] = []

        func push(_ p: Packet) {
            lock.lock()
            events.append(p)
            lock.signal()
            lock.unlock()
        }

        func next(_ label: String, where match: (Packet) -> Bool) -> Packet {
            lock.lock()
            defer { lock.unlock() }
            let deadline = Date().addingTimeInterval(6)
            while true {
                if !events.isEmpty {
                    let p = events.removeFirst()
                    if match(p) { return p }
                } else if !lock.wait(until: deadline) {
                    fatalError("Timeout waiting for \(label)")
                }
            }
        }
    }

    static func check(_ value: Bool, _ label: String) {
        guard value else { fatalError(label) }
    }

    static func rows(_ p: Packet) -> [[Double]] {
        guard let string = p["samples"] as? String, let data = Data(base64Encoded: string),
              data.count % 32 == 0 else { fatalError("bad base64 sample buffer") }
        return data.withUnsafeBytes { raw in
            stride(from: 0, to: raw.count, by: 32).map { offset in
                (0..<4).map { i in raw.loadUnaligned(fromByteOffset: offset + i * 8, as: Double.self) }
            }
        }
    }

    static func main() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("monitor-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let c = Calendar.autoupdatingCurrent
        let midnight = Int64(c.startOfDay(for: Date()).timeIntervalSince1970)
        let stress = CommandLine.arguments.contains("--full-day")
        let startOfToday = Date(timeIntervalSince1970: Double(midnight))
        let fullStart = Int64(c.date(byAdding: .day, value: -3, to: startOfToday)!.timeIntervalSince1970)
        let fullEnd = Int64(c.date(byAdding: .day, value: -2, to: startOfToday)!.timeIntervalSince1970)
        do {
            let db = try History(url: folder.appendingPathComponent("history.sqlite3"))
            if stress {
                for t in fullStart ..< fullEnd {
                    try db.append(time: t, rx: 540_125, tx: 34_660, duration: 1)
                }
            }
            try db.append(time: midnight - 15, rx: 33, tx: 44, duration: 0.5)
        }

        let stream = Stream()
        let app = Monitor(folder: folder)
        app.send = { p in
            check(JSONSerialization.isValidJSONObject(p), "packet must be JSON serializable")
            check(p["issue"] as? Bool == false, "storage error")
            stream.push(p)
        }
        app.status = { down, up, paused in
            stream.push(["type": "status", "valid": down != nil && up != nil, "paused": paused])
        }
        func day(_ index: Int) -> Packet {
            stream.next("day \(index)") { $0["type"] as? String == "day" && $0["index"] as? Int == index }
        }
        func live() -> Packet {
            let p = stream.next("valid connected live tick") {
                $0["type"] as? String == "tick" && $0["rate"] != nil
            }
            let rate = p["rate"] as! [Double]
            check(p["connected"] as? Bool == true && p["paused"] as? Bool == false, "connected state")
            check(rate.count == 3 && rate[0] >= 0 && rate[1] >= 0 && rate[2] > 0, "invalid live rates")
            return p
        }
        func pause() {
            app.setPaused(true)
            let paused = stream.next("pause") {
                $0["type"] as? String == "tick" && $0["paused"] as? Bool == true
            }
            check(paused["rate"] == nil, "pause must not emit measurements")
        }
        func export(_ key: String, _ name: String, expectError: Bool = false) throws -> String {
            let url = folder.appendingPathComponent(name)
            let done = DispatchSemaphore(value: 0)
            app.export(key, to: url) { message in
                check((message != nil) == expectError, "export result \(String(describing: message))")
                done.signal()
            }
            check(done.wait(timeout: .now() + 6) == .success, "export callback")
            if expectError { return "" }
            return try String(contentsOf: url, encoding: .utf8)
        }

        app.start()
        app.setVisible(true)
        let first = day(0)
        let dates = first["days"] as! [Packet]
        check(dates.count == 7 && dates.first?["start"] as? Int64 == midnight, "local calendar")
        check((dates[1]["end"] as? Int64) == midnight, "adjacent days")
        check(rows(first).isEmpty, "no synthetic sample on startup")
        let today = dates[0]["key"] as! String, yesterday = dates[1]["key"] as! String
        let p1 = live(), p2 = live()
        let t1 = p1["now"] as! Int64, t2 = p2["now"] as! Int64
        check(t2 > t1 && t2 - t1 <= 2, "sample cadence")
        print("Live \(p1["name"]!) \(p1["device"]!), two ticks \(t2 - t1) s apart.")
        pause()
        let hold = stream.next("paused heartbeat") {
            $0["type"] as? String == "tick" && $0["paused"] as? Bool == true &&
            ($0["now"] as? Int64 ?? 0) > t2
        }
        check(hold["rate"] == nil, "paused heartbeat must have no rates")
        app.choose(yesterday)
        let past = day(1)
        check(rows(past) == [[Double(midnight - 15), 66, 88, 0.5]], "past sample bytes and day boundaries")
        app.choose(today)
        let current = rows(day(0))
        check(current.count == 2 && current.first == [Double(t1)] + (p1["rate"] as! [Double]),
              "first two real rates restored, no data recorded while paused")
        print("Day switching, pause and binary packet round trip passed.")
        app.setPaused(false)
        let resumed = live()
        check((resumed["now"] as! Int64) > (hold["now"] as! Int64), "resume interval")
        app.resetAfterWake()
        let reset = stream.next("wake baseline") {
            $0["type"] as? String == "tick" && $0["rate"] == nil
        }
        check(reset["paused"] as? Bool == false, "wake is not pause")
        _ = live()
        app.setVisible(false)
        let background = stream.next("hidden status") { $0["type"] as? String == "status" }
        check(background["valid"] as? Bool == true, "hidden collection stops")
        app.setVisible(true)
        let back = rows(day(0))
        check(back.count >= 5, "hidden samples not persisted")
        pause()
        print("Resume, wake baseline, hidden sampling and restored window passed.")
        let fixed = try export(yesterday, "historical.csv")
        check(fixed.hasPrefix("\u{feff}时间(含时区),") && fixed.hasSuffix(",66.00,88.00,33,44,0.500000\r\n"),
              "CSV format, duration and byte count")
        let todayFile = try export(today, "recent.csv")
        let items = todayFile.components(separatedBy: "\r\n")
        check(items.count == back.count + 2 && items[1].split(separator: ",").count == 6,
              "today CSV header, columns and row count")
        _ = try export("invalid", "invalid.csv", expectError: true)
        _ = try export(dates[2]["key"] as! String, "empty.csv", expectError: true)
        print("Historical / today CSV and invalid / empty export checks passed, \(back.count) live samples.")
        if stress {
            let key = dates[3]["key"] as! String
            let start = ProcessInfo.processInfo.systemUptime
            app.choose(key)
            let result = day(3)
            let packetsEnd = ProcessInfo.processInfo.systemUptime
            let samples = rows(result)
            check(samples.count == Int(fullEnd - fullStart), "full-day binary transfer")
            check(samples.last == [Double(fullEnd - 1), 540_125, 34_660, 1], "last full-day second")
            let exportStart = ProcessInfo.processInfo.systemUptime
            let csv = try export(key, "full-day.csv")
            let exportEnd = ProcessInfo.processInfo.systemUptime
            check(csv.components(separatedBy: "\r\n").count == samples.count + 2, "all CSV rows")
            print(String(format: "%d seconds. Snapshot %.3f s, CSV export and re-read %.3f s.",
                         samples.count, packetsEnd - start, exportEnd - exportStart))
        }
    }
}
