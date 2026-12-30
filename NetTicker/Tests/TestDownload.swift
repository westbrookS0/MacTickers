import Foundation

@main enum DownloadTests {
    // All probes are synthetic. The test never reads a real process, user
    // database, or file, and opening a detail never sends a request.
    static func testConsent() {
        let file = CurlProbe.OpenFile(fd: 4, path: "/fixture/Downloads/demo.zip", bytes: 800)
        let job = CurlJob(pid: 900001, start: 111, cwd: "/fixture", threadID: nil, file: file,
                          remoteName: "demo.zip", host: "example.org", safeURL: nil)
        var probes = DownloadInspector.Probes()
        var reads = 0
        probes.startTime = { _ in job.start }
        probes.inspect = { _ in job }
        probes.written = { $0.bytes }
        probes.lookup = { _ in
            reads += 1
            return reads == 1 ? CodexMatch(id: "test", title: "Test", total: 1234) : nil
        }
        let inspector = DownloadInspector(probes: probes)
        let signal = DispatchSemaphore(value: 0)
        var packet: [String: Any] = [:]
        inspector.deliver = { value in packet = value; signal.signal() }
        func wait(_ token: Int) {
            precondition(signal.wait(timeout: .now() + 3) == .success)
            precondition(packet["token"] as? Int == token)
        }
        func open(_ token: Int, codex: Bool = true) {
            inspector.open(pid: job.pid, born: job.start, token: token, codex: codex, rate: 100)
            wait(token)
            precondition(packet["task"] == nil && packet["total"] == nil)
            precondition(packet["bytes"] as? Int64 == 800 && packet["canLookup"] as? Bool == codex)
            precondition(packet["checkedTask"] as? Bool == false)
            precondition(!packet.description.contains("/fixture"))
        }
        open(1)
        precondition(reads == 0)
        inspector.lookupTask(token: 99)
        inspector.lookupTask(token: 1)
        wait(1)
        precondition(reads == 1 && packet["task"] as? String == "Test")
        precondition(packet["checkedTask"] as? Bool == true && packet["canLookup"] as? Bool == false)
        inspector.lookupTask(token: 1)
        inspector.close(token: 1)
        inspector.lookupTask(token: 1)
        open(2)
        precondition(reads == 1)
        inspector.lookupTask(token: 2)
        wait(2)
        precondition(reads == 2 && packet["task"] == nil && packet["state"] as? String == "active")
        open(3, codex: false)
        inspector.lookupTask(token: 3)
        open(4)
        inspector.close()
        precondition(reads == 2)
        print("PASS opt-in task lookup, stale tokens, unavailable database and private path redaction")
    }

    static func main() {
        testConsent()
        var measurement = WriteSpeed()
        let resumed: Int64 = 8_600_000_000
        let fileSize: Int64 = 16_814_137_790
        let speed: Int64 = 5_242_880
        precondition(measurement.record(resumed, at: 1, initialRate: Double(speed)) == Double(speed))
        precondition(measurement.record(resumed + speed, at: 2) == Double(speed))
        precondition(WriteSpeed.estimate(bytes: resumed, total: fileSize, rate: Double(speed)) == 1567)
        precondition(WriteSpeed.estimate(bytes: nil, total: fileSize, rate: Double(speed)) == nil)
        precondition(WriteSpeed.estimate(bytes: resumed, total: nil, rate: Double(speed)) == nil)
        precondition(WriteSpeed.estimate(bytes: resumed, total: fileSize, rate: 0) == nil)
        precondition(WriteSpeed.estimate(bytes: resumed, total: fileSize, rate: .nan) == nil)
        precondition(WriteSpeed.estimate(bytes: fileSize+1, total: fileSize, rate: Double(speed)) == nil)
        precondition(WriteSpeed.estimate(bytes: fileSize, total: fileSize, rate: 0) == 0)
        for t in 3...7 { _ = measurement.record(resumed + speed, at: Double(t)) }
        precondition(measurement.stalled)
        precondition(measurement.record(resumed + speed*2, at: 8)! > 0 && !measurement.stalled)
        precondition(measurement.record(500, at: 9) == nil)
        precondition(measurement.record(1100, at: 10.5) == 400)
        precondition(measurement.record(6000, at: 26) == nil)
        for i in 1...25 {
            let value = measurement.record(6_000 + Int64(i) * 1_000, at: 26 + Double(i))
            precondition(value == 1000)
        }
        let url = URL(string: "https://cdn.example.org/demo.zip")!
        func measure(_ status: Int, _ headers: [String: String]) -> Int64? {
            SizeRequest.length(HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers))
        }
        precondition(measure(200,["Content-Length":"16814137790"]) == 16814137790)
        for code in [302, 206, 404, 500] { precondition(measure(code, ["Content-Length":"60"]) == nil) }
        precondition(measure(200,["Content-Length":"7","Content-Encoding":"gzip"]) == nil)
        precondition(measure(200,["Content-Length":"7","Content-Range":"bytes 1-7/6000"]) == nil)
        print("PASS resumed totals, rolling speed, stalled, resets, ETA, missing lengths and HTTP response checks")
    }
}
