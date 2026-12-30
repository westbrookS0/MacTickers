import Foundation
import Darwin

final class Monitor {
    private let queue = DispatchQueue(label:"local.systemticker.samples",qos:.utility)
    private var timer: DispatchSourceTimer?
    private var metrics: SystemMetrics?
    private var sensors: HardwareSensors?
    private var gpu: GPUReader?
    private var gpuCores: Int?
    private var processReader: GPUProcessReader?
    private var ranking = GPURankWindow()
    private var latestRank: GPURank?
    private var rankState = "warming"
    private var saveRanks = false
    private var systemReader: SystemProcessReader?
    private var systemRank: SystemRank?
    private var systemArchive=SystemRankArchive()
    private var saveSystemRanks = false
    private var identifyPython = false
    private var store: History?
    private var last: Reading?
    private var cores: [Double]?
    private var lastTick: Int64 = 0
    private var activeDay: Int64 = 0
    private var selected = "today"
    private var visible = false
    private var paused = false
    private var storageProblem = false
    private var knownTimeZone = ""
    private let folder: URL
    var send: (([String: Any]) -> Void)?
    var status: ((Reading?, Bool) -> Void)?

    init(folder: URL) { self.folder = folder }
    private var now: Int64 { Int64(Date().timeIntervalSince1970) }
    private var calendar: Calendar {
        var cal = Calendar(identifier:.gregorian)
        cal.timeZone = .autoupdatingCurrent
        return cal
    }
    static var device: String {
        var buf = [CChar](repeating:0,count:256), size = buf.count
        let process = ProcessInfo.processInfo
        let brand = sysctlbyname("machdep.cpu.brand_string", &buf, &size, nil, 0) == 0 ? String(cString:buf) : "Mac"
        return "\(brand)  ·  \(process.processorCount) 核 CPU  ·  \(process.physicalMemory >> 30) GB"
    }
    private func pressure() -> Double? {
        var value: Int32 = 0, size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &value, &size, nil, 0) == 0,
              [1,2,4].contains(value) else { return nil }
        return Double(value)
    }
    func start() {
        queue.async {
            do {
                try FileManager.default.createDirectory(at:self.folder,withIntermediateDirectories:true,
                                                        attributes:[.posixPermissions:0o700])
                self.store = try History(url:self.folder.appendingPathComponent("history-v1.sqlite3"))
            } catch {
                self.storageProblem = true
                NSLog("History: %@",error.localizedDescription)
            }
            self.reset()
            let timer = DispatchSource.makeTimerSource(queue:self.queue)
            self.timer = timer
            let delay = 1.35 - Date().timeIntervalSince1970.truncatingRemainder(dividingBy:1)
            timer.schedule(deadline:.now() + delay, repeating:.seconds(1),leeway:.milliseconds(45))
            timer.setEventHandler { [weak self] in self?.tick() }
            timer.resume()
        }
    }
    func setVisible(_ value: Bool) {
        queue.async { self.visible = value; if value { self.snapshot() } }
    }
    func choose(_ key: String) {
        queue.async { self.selected = key; self.snapshot() }
    }
    func setIdentifyPython(_ value: Bool) {
        queue.async {
            guard self.identifyPython != value else { return }
            self.identifyPython = value
            self.systemReader?.setIdentifyPython(value)
            // The GPU rolling window can carry process labels for three
            // seconds. Never re-archive those labels after an opt-out.
            self.ranking = GPURankWindow()
            self.systemArchive = SystemRankArchive()
        }
    }
    func setSaveRanks(_ value: Bool) {
        queue.async { self.saveRanks = value }
    }
    func setSaveSystemRanks(_ value: Bool) {
        queue.async {
            self.saveSystemRanks=value
            if !value { self.systemArchive=SystemRankArchive() }
        }
    }
    func requestSystemRank(at time:Int64, metric:Int) {
        guard metric == 0 || metric == 1 || metric == 5 else { return }
        requestRanks(at:time, metric:metric)
    }
    func requestRank(at time:Int64) { requestRanks(at:time, metric:6) }

    // A grouped row and its detail view use rankings at the same second.
    // Reading each archive independently also works when only one was saved.
    private func requestRanks(at time:Int64, metric:Int) {
        guard time > 0, time < Int64.max else { return }
        queue.async {
            guard self.visible else { return }
            var reply:[String:Any] = ["type":metric == 6 ? "gpuRank" : "systemRank","at":time,"metric":metric]
            var system:SystemRank?, gpu:GPURank?
            if time == self.last?.time {
                system = self.systemRank
                gpu = self.latestRank
            } else {
                do {
                    let frames = try self.store?.systemProcesses(from:time-time%60,through:time) ?? []
                    system = SystemRankArchive.decode(frames,at:time)
                } catch { if metric != 6 { reply["failed"] = true } }
                do {
                    if let data = try self.store?.gpuProcesses(at:time) { gpu = GPURank.decoded(data) }
                } catch { if metric == 6 { reply["failed"] = true } }
            }
            self.addRanks(system, gpu, to:&reply)
            self.send?(reply)
        }
    }
    private func addRanks(_ system:SystemRank?, _ gpu:GPURank?, to payload:inout [String:Any]) {
        if let cpu = system?.json(metric:0) { payload["cpuRank"] = cpu }
        if let ram = system?.json(metric:1) { payload["ramRank"] = ram }
        if let energy = system?.json(metric:5) { payload["energyRank"] = energy }
        if let gpu { payload["processRank"] = gpu.json }
    }
    func setPaused(_ value: Bool) {
        queue.async {
            guard self.paused != value else { return }
            self.paused = value
            if value { self.flush() }
            self.reset()
        }
    }
    func resetAfterWake() { queue.async { self.reset() } }
    func prepareForSleep() { queue.sync { flush() } }
    func stop() {
        queue.sync {
            timer?.cancel()
            timer = nil
            flush()
            store = nil
            sensors = nil
            gpu = nil
            processReader = nil
            systemReader = nil
            metrics = nil
        }
    }
    private func flush() {
        do { try store?.flush() } catch { storageProblem = true }
    }
    private func reset() {
        metrics = paused ? nil : SystemMetrics()
        sensors = paused ? nil : HardwareSensors()
        gpu = paused ? nil : GPUReader()
        processReader = paused ? nil : GPUProcessReader()
        systemReader = paused ? nil : SystemProcessReader(identifyPython: identifyPython)
        systemArchive = SystemRankArchive()
        ranking = GPURankWindow()
        rankState = "warming"
        tick(force:true)
    }
    private func sample(at t: Int64) -> Reading? {
        guard let metrics, let sensors else { return nil }
        let m = metrics.read()
        systemRank = systemReader?.read().map { SystemRank($0) }
        let h = sensors.read()
        let g = gpu?.read()
        let first = rankState == "warming"
        var labels=[Int:PythonTask]()
        if let systemRank {
            for (pid,row) in systemRank.entries {
                if let task=row.task { labels[pid]=task }
            }
        }
        latestRank = ranking.append(processReader?.read(),at:t,tasks:labels)
        rankState = latestRank != nil ? "ready" : (first ? "baseline" : "unavailable")
        if let count = g?.coreCount { gpuCores = count }
        cores = m.perCore
        let fans = h.fans ?? []
        let thermal = Double(ProcessInfo.processInfo.thermalState.rawValue)
        let values: [Double?] = [
            m.cpuPercent, m.memoryUsed, m.swapUsed, fans.max(), h.batteryC,
            m.userPercent, m.systemPercent, m.load1, m.memoryTotal, m.compressed,
            m.swapTotal, m.swapInPerSecond, m.swapOutPerSecond, fans.first, fans.dropFirst().first,
            sensors.chargePercent, sensors.powerState, thermal, pressure(),
            sensors.systemWatts, sensors.inputWatts, sensors.batteryWatts,
            g?.utilization, g?.renderer, g?.tiler, g?.inUseBytes, sensors.cpuC
        ]
        return Reading(t,values)
    }
    private func days(_ epoch: Int64) -> [[String: Any]] {
        let c = calendar, today = c.startOfDay(for: Date(timeIntervalSince1970:Double(epoch)))
        return (0..<7).map { offset in
            let d = c.date(byAdding:.day,value:-offset,to:today)!
            let e = c.date(byAdding:.day,value:1,to:d)!
            let parts = c.dateComponents([.year,.month,.day],from:d)
            let key = String(format:"%04d-%02d-%02d",parts.year!,parts.month!,parts.day!)
            return ["key":key,"start":Int64(d.timeIntervalSince1970),"end":Int64(e.timeIntervalSince1970)]
        }
    }
    private func packet(_ time: Int64) -> [String: Any] {
        var packet: [String: Any] = ["type":"tick","now":time,"paused":paused,"issue":storageProblem]
        if let gpuCores { packet["gpuCores"] = gpuCores }
        packet["rankState"] = rankState
        packet["systemRankState"] = systemRank == nil ? "unavailable" : "baseline"
        if let last, systemRank != nil || latestRank != nil {
            packet["rankAt"] = last.time
            addRanks(systemRank, latestRank, to:&packet)
        }
        packet["energyRankState"] = packet["energyRank"] != nil ? "ready" :
            (systemRank?.durationMS == 0 ? "baseline" : "unavailable")
        if let last, !paused {
            packet["latest"] = last.json
            packet["at"] = last.time
            packet["cores"] = cores ?? []
        }
        return packet
    }
    private func tick(force: Bool = false) {
        let t = now
        guard force || lastTick != t else { return }
        if !paused, last?.time != t, let row = sample(at:t) {
            last = row
            if let db = store {
                do {
                    var processes:Data?
                    if saveSystemRanks, let systemRank {
                        processes=systemArchive.encode(systemRank,at:t)
                    }
                    try db.append(row, gpuProcesses:saveRanks ? latestRank?.encoded() : nil, systemProcesses:processes)
                    storageProblem = false
                } catch {
                    systemArchive=SystemRankArchive()
                    if !storageProblem { NSLog("Write: %@", error.localizedDescription) }
                    storageProblem = true
                }
            }
        }
        let wentBack = t < lastTick
        lastTick = t
        if !paused || force { status?(last,paused) }
        guard visible else { return }
        let start = Int64(calendar.startOfDay(for: Date(timeIntervalSince1970:Double(t))).timeIntervalSince1970)
        if start != activeDay || knownTimeZone != calendar.timeZone.identifier || wentBack { snapshot() }
        else { send?(packet(t)) }
    }
    private func snapshot() {
        guard visible else { return }
        let t = now, dates = days(t)
        knownTimeZone = calendar.timeZone.identifier
        activeDay = dates[0]["start"] as! Int64
        let index = dates.firstIndex { ($0["key"] as? String) == selected } ?? 0
        if index == 0 { selected = "today" }
        let start = dates[index]["start"] as! Int64, end = dates[index]["end"] as! Int64
        var p = packet(t)
        p["type"] = "day"
        p["sampleStride"] = Reading.columns.count + 1
        p["days"] = dates
        p["index"] = index
        do { p["samples"] = try store?.snapshot(start, min(t + 1,end)) ?? "" }
        catch { p["issue"] = true; p["samples"] = ""; NSLog("Read: %@", error.localizedDescription) }
        send?(p)
    }
    func export(_ key: String, to url: URL, completion: @escaping (String?) -> Void) {
        queue.async {
            guard let db = self.store,
                  let day = self.days(self.now).first(where:{ ($0["key"] as? String) == key }),
                  let start = day["start"] as? Int64, let end = day["end"] as? Int64 else {
                completion("找不到这一天的记录"); return
            }
            do {
                let rows = try db.rows(start,end)
                guard !rows.isEmpty else { completion("这一天没有采样数据"); return }
                let zone = self.calendar.timeZone
                DispatchQueue.global(qos:.utility).async {
                    do {
                        try History.csv(rows,timeZone:zone).write(to:url, atomically:true,encoding:.utf8)
                        completion(nil)
                    } catch { completion("导出失败，" + error.localizedDescription) }
                }
            } catch { completion("导出失败，" + error.localizedDescription) }
        }
    }
}
