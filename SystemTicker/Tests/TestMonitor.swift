import Foundation

@main
struct TestMonitor {
    static func main() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("SystemTicker-Test-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:base) }
        let monitor = Monitor(folder:base)
        let next = DispatchSemaphore(value:0)
        var events = [[String: Any]]()
        let lock = NSLock()
        monitor.send = { message in
            precondition(JSONSerialization.isValidJSONObject(message))
            lock.lock(); events.append(message); lock.unlock()
            next.signal()
        }
        func wait(for match: ([String: Any]) -> Bool) -> [String: Any] {
            let deadline = DispatchTime.now() + 7
            while next.wait(timeout:deadline) == .success {
                lock.lock();let msg = events.removeFirst();lock.unlock()
                if match(msg) { return msg }
            }
            preconditionFailure("Expected a monitor event")
        }
        monitor.start()
        monitor.setVisible(true)
        let snapshot = wait { $0["type"] as? String == "day" }
        let dates = snapshot["days"] as! [[String: Any]]
        precondition(dates.count == 7 && snapshot["issue"] as? Bool == false)
        let firstTime = snapshot["at"] as! Int64
        // Start with privacy defaults, then enable history for the replay tests.
        monitor.setSaveRanks(true)
        monitor.setSaveSystemRanks(true)
        let tick = wait { ($0["latest"] as? [Any])?.first is Double }
        let latest = tick["latest"] as! [Any]
        precondition(latest.count == 27 && latest.count == Reading.columns.count)
        precondition(snapshot["sampleStride"] as? Int == latest.count + 1)
        if let temp = latest[26] as? Double { precondition(temp.isFinite && (0...130).contains(temp)) }
        let cpu = latest[0] as! Double
        let user = latest[5] as! Double
        let sys = latest[6] as! Double
        precondition((0...100).contains(cpu) && abs(cpu-user-sys)<0.001)
        let cores = tick["cores"] as! [Double]
        precondition(!cores.isEmpty && cores.allSatisfy { (0...100).contains($0) })
        let used = latest[1] as! Double, total = latest[8] as! Double
        precondition(used>0 && used<=total && total == Double(ProcessInfo.processInfo.physicalMemory))
        if let swap=latest[2] as? Double, let alloc=latest[10] as? Double {
            precondition(swap>=0 && swap<=alloc)
        }
        if let fans=latest[3] as? Double {
            precondition(fans >= 0 && fans <= 30000)
            precondition(fans >= ([latest[13],latest[14]].compactMap { $0 as? Double }.max() ?? 0))
        }
        for i in 19...21 {
            if let v = latest[i] as? Double { precondition(v.isFinite && abs(v) <= 500 && (i == 21 || v >= 0)) }
        }
        for i in 22...24 {
            if let v = latest[i] as? Double { precondition(v.isFinite && (0...100).contains(v)) }
        }
        if let bytes = latest[25] as? Double { precondition(bytes.isFinite && bytes >= 0) }
        if let cores = tick["gpuCores"] as? Int { precondition(cores>0); print("GPU cores:",cores) }
        for (key,value) in zip(Reading.columns,latest) { print(key,value) }
        print("Device:",Monitor.device,"cores:",cores.count)
        let observed = tick["at"] as! Int64
        monitor.requestRank(at:observed)
        let currentRank = wait { $0["type"] as? String == "gpuRank" }
        precondition((currentRank["at"] as? Int64) == observed)
        if let rank = tick["processRank"] as? [String: Any] {
            precondition(rank["seconds"] as! Double > 0)
            precondition((currentRank["processRank"] as? NSDictionary)?.isEqual(rank) == true)
            print("GPU process count:", (rank["rows"] as! [[Any]]).count)
        }
        monitor.requestRank(at:observed - 3600)
        let absent = wait { $0["type"] as? String == "gpuRank" }
        precondition(absent["processRank"] == nil)
        monitor.setPaused(true)
        let paused = wait { $0["paused"] as? Bool == true }
        precondition(paused["latest"] == nil)
        Thread.sleep(forTimeInterval:2.1)
        monitor.setPaused(false)
        let resumed = wait { $0["paused"] as? Bool == false && $0["latest"] != nil }
        let baseline = resumed["latest"] as! [Any]
        precondition(baseline[0] is NSNull && baseline[11] is NSNull && baseline[12] is NSNull)
        let after = wait { ($0["latest"] as? [Any])?.first is Double }
        let old = after["at"] as! Int64
        monitor.setVisible(false)
        Thread.sleep(forTimeInterval:2.1)
        monitor.setVisible(true)
        let visible = wait { $0["type"] as? String == "day" }
        precondition(visible["at"] as! Int64 > old)
        monitor.requestRank(at:observed)
        func checkSameSample(_ response:[String:Any]) {
            precondition(response["at"] as? Int64 == observed)
            for key in ["cpuRank","ramRank","processRank","energyRank"] {
                if let expected = tick[key] as? NSDictionary {
                    precondition((response[key] as? NSDictionary)?.isEqual(expected) == true)
                } else { precondition(response[key] == nil) }
            }
        }
        let stored = wait { $0["type"] as? String == "gpuRank" }
        checkSameSample(stored)
        if let rank = tick["processRank"] as? [String: Any] {
            precondition((stored["processRank"] as? NSDictionary)?.isEqual(rank) == true)
        }
        for (metric, key) in [(0,"cpuRank"),(1,"ramRank"),(5,"energyRank")] {
            monitor.requestSystemRank(at:observed,metric:metric)
            let replay=wait { $0["type"] as? String == "systemRank" }
            checkSameSample(replay)
            precondition(replay["metric"] as? Int == metric && replay["at"] as? Int64 == observed)
            guard let wanted=tick[key] as? [String:Any] else {
                precondition(metric == 5 && tick["energyRankState"] as? String == "unavailable")
                continue
            }
            precondition((replay[key] as? NSDictionary)?.isEqual(wanted)==true)
            print(key,"verified live and replay", (wanted["rows"] as! [[Any]]).count)
            monitor.requestSystemRank(at:observed-3600,metric:metric)
            let legacy=wait { $0["type"] as? String == "systemRank" }
            precondition(legacy[key]==nil)
        }
        monitor.setSaveRanks(false)
        let cpuOnly = wait { $0["type"] as? String == "tick" && ($0["at"] as? Int64 ?? 0) > (visible["at"] as! Int64) + 1 }
        monitor.setSaveSystemRanks(false)
        let privateTick = wait { $0["type"] as? String == "tick" && ($0["at"] as? Int64 ?? 0) > (cpuOnly["at"] as! Int64) + 1 }
        monitor.requestSystemRank(at:cpuOnly["at"] as! Int64,metric:0)
        let partial = wait { $0["type"] as? String == "systemRank" }
        precondition(partial["processRank"] == nil && partial["cpuRank"] != nil && partial["ramRank"] != nil)
        precondition((partial["energyRank"] != nil) == (cpuOnly["energyRank"] != nil))
        let privateTime = privateTick["at"] as! Int64
        monitor.choose(dates[1]["key"] as! String)
        let prev = wait { $0["index"] as? Int == 1 }
        precondition(prev["samples"] as? String == "")
        monitor.choose("today")
        _ = wait { $0["index"] as? Int == 0 }
        let csv = base.appendingPathComponent("out.csv")
        let saved = DispatchSemaphore(value:0)
        monitor.export(dates[0]["key"] as! String, to:csv) { error in
            precondition(error == nil);saved.signal()
        }
        precondition(saved.wait(timeout:.now()+5) == .success)
        let text = try String(contentsOf:csv,encoding:.utf8)
        precondition(text.contains("GPU") && text.contains("CPU温度") && text.contains("Swap已用") && text.components(separatedBy:"\r\n").count >= 5)
        monitor.prepareForSleep()
        monitor.resetAfterWake()
        monitor.stop()
        let db = try History(url:base.appendingPathComponent("history-v1.sqlite3"))
        let rows = try db.rows(0,Int64.max)
        let defaultGPU = try db.gpuProcesses(at:firstTime)
        let defaultSystem = try db.systemProcesses(from:firstTime,through:firstTime)
        precondition(defaultGPU == nil && defaultSystem.isEmpty)
        let privateValue = try db.gpuProcesses(at:privateTime)
        precondition(privateValue == nil)
        let noHistory = try db.systemProcesses(from:privateTime,through:privateTime)
        precondition(noHistory.isEmpty && privateTick["cpuRank"] != nil && privateTick["ramRank"] != nil)
        precondition(rows.count >= 4)
        precondition(zip(rows,rows.dropFirst()).contains { $1.time-$0.time > 1 })
        print("Monitor passed: pause, resume, hidden sampling, dates, CSV, wake, flush and reopen")
    }
}
