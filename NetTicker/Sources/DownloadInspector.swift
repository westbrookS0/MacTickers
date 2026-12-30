import Foundation
import Darwin

/// Measurements are of a single file, never of app-wide or proxy traffic.
struct WriteSpeed {
    private var samples = [(time: Double, bytes: Int64)]()
    private var lastChange: Double?
    private(set) var stalled = false

    mutating func record(_ size: Int64, at time: Double, initialRate: Double? = nil) -> Double? {
        if let last = samples.last, size < last.bytes || time <= last.time || time - last.time > 4 {
            samples.removeAll()
        }
        if samples.last?.bytes != size { lastChange = time }
        samples.append((time, size))
        while samples.count > 2 && samples[1].time <= time - 10 { samples.removeFirst() }
        stalled = time - (lastChange ?? time) >= 5
        guard !stalled else { return 0 }
        let first = samples[0], elapsed = time - first.time
        if elapsed < 0.35 { return initialRate.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } }
        return Double(size - first.bytes) / elapsed
    }

    static func estimate(bytes: Int64?, total: Int64?, rate: Double?) -> Double? {
        guard let bytes, let total, bytes >= 0, total > 0, total >= bytes else { return nil }
        if bytes == total { return 0 }
        guard let rate, rate.isFinite, rate > 0 else { return nil }
        let seconds = ceil(Double(total - bytes) / rate)
        return seconds.isFinite ? seconds : nil
    }
}

/// This code only runs when the user explicitly asks the source for the file
/// size. No automatic probes, redirects, login challenges or shared credentials.
final class SizeRequest: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let trust = challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
        return (trust ? .performDefaultHandling : .cancelAuthenticationChallenge, nil)
    }

    static func length(_ response: HTTPURLResponse?) -> Int64? {
        guard let response, response.statusCode == 200,
              response.value(forHTTPHeaderField: "Content-Range") == nil,
              (response.value(forHTTPHeaderField: "Content-Encoding") ?? "identity").lowercased() == "identity",
              let header = response.value(forHTTPHeaderField: "Content-Length"),
              let n = Int64(header), n > 0 else { return nil }
        return n
    }

    static func start(_ url: URL, _ completion: @escaping (Int64?) -> Void) -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpShouldSetCookies = false
        cfg.httpCookieStorage = nil
        cfg.urlCredentialStorage = nil
        cfg.urlCache = nil
        cfg.timeoutIntervalForResource = 9
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 7)
        request.httpMethod = "HEAD"
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let session = URLSession(configuration: cfg, delegate: SizeRequest(), delegateQueue: nil)
        session.dataTask(with: request) { _, response, error in
            completion(error == nil ? length(response as? HTTPURLResponse) : nil)
            session.finishTasksAndInvalidate()
        }.resume()
        return session
    }
}

/// One click selects one process incarnation. The detail window is independent
/// of the ranking, which can reorder or briefly omit idle processes.
final class DownloadInspector {
    private let queue = DispatchQueue(label: "net.flow.download-detail", qos: .utility)
    // Keep optional access behind its own user action. The default closures
    // neither create a CodexLookup nor open a database during startup.
    struct Probes {
        var startTime: (Int32) -> UInt64? = CurlProbe.startTime
        var inspect: (Int32) -> CurlJob? = CurlProbe.inspect
        var written: (CurlJob) -> Int64? = CurlProbe.writtenBytes
        var lookup: (CurlJob) -> CodexMatch? = { job in
            CodexLookup().lookup(threadID: job.threadID, cwd: job.cwd, output: job.output,
                                 remoteName: job.remoteName, host: job.host, safeURL: job.safeURL)
        }
    }
    private let probes: Probes

    init(probes: Probes = Probes()) { self.probes = probes }

    var deliver: (([String: Any]) -> Void)?
    private var timer: DispatchSourceTimer?
    private var request: URLSession?
    private var selected: Selection?

    private final class Selection {
        let token: Int
        var job: CurlJob
        let codex: Bool
        var match: CodexMatch?
        var total: Int64?
        var received: Int64?
        var speed = WriteSpeed()
        var rate: Double?
        var status = "active"
        var source = ""
        var query = ""
        var checkedTask = false
        var canLookup: Bool { (codex || job.threadID != nil) && !checkedTask && status != "ended" }
        var tries = 0
        init(token: Int, job: CurlJob, codex: Bool) {
            self.token = token
            self.job = job
            self.codex = codex
        }
    }

    func open(pid: Int32, born: UInt64, token: Int, codex: Bool, rate: Double) {
        queue.async {
            self.clear()
            guard born != 0, self.probes.startTime(pid) == born,
                  let job = self.probes.inspect(pid), job.pid == pid, job.start == born else {
                self.deliver?(["type":"download", "token":token, "pid":Int(pid), "state":"unavailable"])
                return
            }
            let current = Selection(token: token, job: job, codex: codex)
            self.selected = current
            self.sample(current, initial: rate)
            guard self.selected === current, current.status == "active" else { return }
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            self.timer = timer
            timer.schedule(deadline: .now() + 1, repeating: .seconds(1), leeway: .milliseconds(60))
            timer.setEventHandler { [weak self, weak current] in
                guard let self, let current, self.selected === current else { return }
                self.sample(current)
            }
            timer.resume()
        }
    }

    func close(token: Int? = nil) {
        queue.async {
            if token == nil || self.selected?.token == token { self.clear() }
        }
    }

    private func clear() {
        timer?.cancel()
        timer = nil
        request?.invalidateAndCancel()
        request = nil
        selected = nil
    }

    // One click grants exactly one lookup for this open detail, never a
    // persistent preference or an automatic retry on later downloads.
    func lookupTask(token: Int) {
        queue.async {
            guard let current = self.selected, current.token == token, current.canLookup else { return }
            current.checkedTask = true
            current.match = self.probes.lookup(current.job)
            if let length = current.match?.total, length > 0, length >= (current.received ?? 0),
               current.total == nil, self.request == nil {
                current.total = length
                current.source = "local"
            }
            self.publish(current)
        }
    }

    private func sample(_ current: Selection, initial: Double? = nil) {
        var job = current.job
        let alive = probes.startTime(job.pid) == job.start
        if alive, job.output == nil, current.tries < 5 {
            current.tries += 1
            if let updated = probes.inspect(job.pid), updated.pid == job.pid,
               updated.start == job.start, updated.output != nil {
                job = updated
                current.job = updated
            }
        }
        let size = alive ? probes.written(job) : nil
        if let size {
            current.received = size
            if let total = current.total, total < size {
                current.total = nil
                current.source = ""
                current.query = "mismatch"
            }
            current.rate = current.speed.record(size, at: ProcessInfo.processInfo.systemUptime, initialRate: initial)
        } else {
            current.rate = nil
        }
        if !alive || (job.file != nil && size == nil) {
            current.status = current.received != nil && current.received == current.total ? "finished" : "ended"
            current.rate = nil
            timer?.cancel()
            timer = nil
            request?.invalidateAndCancel()
            request = nil
        } else if size != nil, current.received == current.total {
            current.status = "finished"
        } else {
            current.status = current.speed.stalled ? "stalled" : "active"
        }
        publish(current)
    }

    func querySize(token: Int) {
        queue.async {
            guard let current = self.selected, current.token == token, self.request == nil,
                  current.total == nil, current.received != nil,
                  ["active","stalled"].contains(current.status),
                  let url = current.job.safeURL, url.scheme == "https", url.user == nil,
                  url.password == nil, url.query == nil, url.fragment == nil,
                  self.probes.startTime(current.job.pid) == current.job.start else { return }
            current.query = "loading"
            self.publish(current)
            self.request = SizeRequest.start(url) { [weak self, weak current] length in
                guard let self, let current else { return }
                self.queue.async {
                    guard self.selected === current, self.request != nil else { return }
                    self.request = nil
                    if let length, length >= (current.received ?? 0) {
                        current.total = length
                        current.source = "server"
                        current.query = ""
                    } else { current.query = "failed" }
                    self.publish(current)
                }
            }
        }
    }

    private func publish(_ current: Selection) {
        let job = current.job
        var data: [String: Any] = ["type": "download", "pid": Int(job.pid), "token": current.token,
            "state": current.status, "source": current.source, "query": current.query,
            "canLookup": current.canLookup, "checkedTask": current.checkedTask,
            "canQuery": job.safeURL != nil && current.received != nil && current.total == nil &&
                ["active","stalled"].contains(current.status)]
        data["file"] = job.output.map { ($0 as NSString).lastPathComponent }
        data["task"] = current.match?.title
        data["name"] = job.remoteName
        data["host"] = job.host
        data["bytes"] = current.received
        data["total"] = current.total
        data["rate"] = current.rate
        data["eta"] = WriteSpeed.estimate(bytes: current.received, total: current.total, rate: current.rate)
        deliver?(data)
    }
}
