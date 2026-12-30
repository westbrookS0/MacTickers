import Foundation

/// All mutable state (including the SQLite handle) belongs to this queue.
final class Monitor {
    private let queue = DispatchQueue(label: "net.flow.monitor", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var sampler: NetworkSampler?
    private var store: History?
    private var last: NetworkReading?
    private var lastTime: Int64 = 0
    private var activeDay: Int64 = 0
    private var selected = "today"
    private var visible = false
    private var paused = false
    private var storageProblem = false
    private var knownTimeZone = ""
    private let folder: URL
    var send: (([String: Any]) -> Void)?
    var status: ((Double?, Double?, Bool) -> Void)?

    init(folder: URL) { self.folder = folder }
    private var now: Int64 { Int64(Date().timeIntervalSince1970) }
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .autoupdatingCurrent
        return c
    }

    func start() {
        queue.async {
            do {
                try FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                self.store = try History(url: self.folder.appendingPathComponent("history.sqlite3"))
            } catch {
                self.storageProblem = true
                NSLog("History unavailable: %@", String(describing: error))
            }
            self.sampler = NetworkSampler()
            self.tick()
            let source = DispatchSource.makeTimerSource(flags: [.strict], queue: self.queue)
            self.timer = source
            let delay = 1.4 - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1)
            source.schedule(deadline: .now() + delay, repeating: .seconds(1), leeway: .milliseconds(30))
            source.setEventHandler { [weak self] in self?.tick() }
            source.resume()
        }
    }

    func setVisible(_ value: Bool) {
        queue.async {
            self.visible = value
            if value { self.snapshot() }
        }
    }

    func choose(_ key: String) {
        queue.async {
            self.selected = key
            self.snapshot()
        }
    }

    func setPaused(_ value: Bool) {
        queue.async {
            guard self.paused != value else { return }
            self.paused = value
            self.resetSampler()
        }
    }

    func resetAfterWake() { queue.async { self.resetSampler() } }
    private func resetSampler() {
        sampler = paused ? nil : NetworkSampler()
        last = nil
        tick()
    }

    private func days(_ epoch: Int64) -> [[String: Any]] {
        let c = calendar, today = c.startOfDay(for: Date(timeIntervalSince1970: Double(epoch)))
        return (0..<7).map { offset in
            let d = c.date(byAdding: .day, value: -offset, to: today)!
            let e = c.date(byAdding: .day, value: 1, to: d)!
            let parts = c.dateComponents([.year, .month, .day], from: d)
            let key = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
            return ["key": key, "start": Int64(d.timeIntervalSince1970), "end": Int64(e.timeIntervalSince1970)]
        }
    }

    private func packet(_ time: Int64, includeRate: Bool) -> [String: Any] {
        var p: [String: Any] = ["type": "tick", "now": time, "paused": paused, "issue": storageProblem,
                                 "device": last?.device ?? "", "name": last?.name ?? "",
                                 "connected": last?.connected ?? false]
        if let r = last, r.valid && includeRate {
            p["rate"] = [Double(r.rx) / r.interval, Double(r.tx) / r.interval, r.interval]
        }
        return p
    }

    private func tick() {
        let r = sampler?.sample()
        let time = now
        last = r
        let usable = r?.valid == true && time != lastTime
        if let r = r, usable, let db = store {
            do {
                try db.append(time: time, rx: r.rx, tx: r.tx, duration: r.interval)
                storageProblem = false
            } catch {
                if !storageProblem { NSLog("Write failed: %@", String(describing: error)) }
                storageProblem = true
            }
        }
        let wentBack = time < lastTime
        lastTime = time
        if let r = r, usable {
            status?(Double(r.rx) / r.interval, Double(r.tx) / r.interval, paused)
        } else { status?(nil, nil, paused) }
        guard visible else { return }
        let start = Int64(calendar.startOfDay(for: Date(timeIntervalSince1970: Double(time))).timeIntervalSince1970)
        if start != activeDay || knownTimeZone != calendar.timeZone.identifier || wentBack {
            snapshot()
        } else { send?(packet(time, includeRate: usable)) }
    }

    private func snapshot() {
        guard visible else { return }
        let time = now, dates = days(time)
        knownTimeZone = calendar.timeZone.identifier
        activeDay = dates[0]["start"] as! Int64
        let index = dates.firstIndex { ($0["key"] as? String) == selected } ?? 0
        if index == 0 { selected = "today" }
        let start = dates[index]["start"] as! Int64, end = dates[index]["end"] as! Int64
        var p = packet(time, includeRate: time - lastTime <= 1)
        p["type"] = "day"
        p["days"] = dates
        p["index"] = index
        // One binary transfer per day change. The live path sends only a single new sample.
        do {
            let rows = try store?.buckets(since: start, until: min(time + 1, end), step: 1) ?? []
            var data = [Double]()
            data.reserveCapacity(rows.count * 4)
            for row in rows {
                data.append(row[0]); data.append(row[1]); data.append(row[2]); data.append(row[5])
            }
            p["samples"] = data.withUnsafeBytes { Data($0).base64EncodedString() }
        } catch {
            p["issue"] = true
            p["samples"] = ""
            NSLog("Read failed: %@", String(describing: error))
        }
        send?(p)
    }

    func export(_ key: String, to url: URL, completion: @escaping (String?) -> Void) {
        queue.async {
            guard let db = self.store,
                  let day = self.days(self.now).first(where: { $0["key"] as? String == key }),
                  let start = day["start"] as? Int64, let end = day["end"] as? Int64 else {
                completion("找不到这一天的记录"); return
            }
            do {
                let rows = try db.buckets(since: start, until: end, step: 1)
                guard !rows.isEmpty else { completion("这一天没有采样数据"); return }
                let timeZone = self.calendar.timeZone
                DispatchQueue.global(qos: .utility).async {
                    var csv = "\u{feff}时间(含时区),下载(B/s),上传(B/s),下载字节,上传字节,采样时长(秒)\r\n"
                    let format = ISO8601DateFormatter()
                    format.timeZone = timeZone
                    for row in rows {
                        let timestamp = format.string(from: Date(timeIntervalSince1970: row[0]))
                        csv += timestamp + String(format: ",%.2f,%.2f,%lld,%lld,%.6f\r\n",
                                                  row[1], row[2], Int64((row[1] * row[5]).rounded()),
                                                  Int64((row[2] * row[5]).rounded()), row[5])
                    }
                    do {
                        try csv.write(to: url, atomically: true, encoding: .utf8)
                        completion(nil)
                    } catch { completion("导出失败，" + error.localizedDescription) }
                }
            } catch { completion("导出失败，" + error.localizedDescription) }
        }
    }
}
