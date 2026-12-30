import Foundation
import Darwin

/// A single, unprivileged nettop helper. Never block the NIC timer, database or UI.
/// No raw socket rows, addresses, process names or application rates go to disk.
final class TrafficReader {
    private let queue = DispatchQueue(label: "net.flow.app-traffic", qos: .utility)
    private let resolver = AppIdentityResolver()
    private var child: Process?
    private var input: DispatchSourceRead?
    private var watchdog: DispatchSourceTimer?
    private var flush: DispatchWorkItem?
    private var buffer = Data()
    private var history = TrafficHistory()
    private var active = false, baseline = true
    private var lastFrame: TimeInterval = 0, lastWall: TimeInterval = 0
    private var incoming: TimeInterval = 0, incomingWall: TimeInterval = 0
    private var nextRetry: TimeInterval = 0, retryDelay: Double = 2
    private var proxyPorts = Set<UInt16>()
    private var checkedProxyAt: TimeInterval = 0
    private var window = 1
    private var state = "starting"
    private var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }
    var deliver: ((TrafficResult, TrafficResult, Int) -> Void)?

    func setActive(_ enabled: Bool, restart: Bool = false) {
        queue.async {
            guard enabled != self.active || restart else { return }
            self.active = enabled
            self.cleanUp()
            self.watchdog?.cancel()
            self.watchdog = nil
            if !enabled { self.state = "paused"; self.publish(); return }
            let watch = DispatchSource.makeTimerSource(queue: self.queue)
            watch.schedule(deadline: .now() + 2, repeating: .seconds(2), leeway: .milliseconds(250))
            watch.setEventHandler { [weak self] in self?.check() }
            self.watchdog = watch
            watch.resume()
            self.retryDelay = 2
            self.launch()
        }
    }

    func stop() {
        queue.sync {
            active = false
            watchdog?.cancel()
            watchdog = nil
            cleanUp()
        }
    }

    func choose(_ seconds: Int) {
        guard [1, 10, 60].contains(seconds) else { return }
        queue.async { self.window = seconds; self.publish() }
    }

    private func check() {
        guard active else { return }
        if child == nil {
            if uptime >= nextRetry { launch() }
        } else if uptime - lastFrame > 4.5 { failed() }
    }

    private func publish() {
        let brief = state == "live" ? history.result(seconds: 1) : TrafficResult(state: state)
        let full = window == 1 || state != "live" ? brief : history.result(seconds: window)
        deliver?(brief, full, window)
    }

    private func cleanUp() {
        flush?.cancel()
        flush = nil
        input?.cancel()
        input = nil
        if let process = child {
            child = nil
            if process.isRunning { process.terminate() }
        }
        buffer = Data()
        history = TrafficHistory()
    }

    private func failed() {
        cleanUp()
        state = "unavailable"
        publish()
        nextRetry = uptime + retryDelay
        retryDelay = min(60, retryDelay * 2)
    }

    private func launch() {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        process.arguments = ["-n", "-x", "-d", "-s", "1", "-L", "0", "-J", "interface,bytes_in,bytes_out"]
        // Darwin stdio otherwise buffers several samples when stdout is a pipe.
        process.environment = ["LC_ALL": "C", "STDBUF1": "L"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        let handle = pipe.fileHandleForReading, fd = handle.fileDescriptor
        guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { failed(); return }
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setCancelHandler { try? handle.close() }
        source.setEventHandler { [weak self, weak process] in
            guard let self, let process, self.child === process else { return }
            self.readAvailable(fd: fd)
        }
        lastFrame = uptime
        lastWall = Date().timeIntervalSinceReferenceDate
        baseline = true
        checkedProxyAt = 0
        input = source
        child = process
        source.resume()
        do { try process.run() }
        catch { failed(); return }
        state = "starting"
        publish()
    }

    private func readAvailable(fd: Int32) {
        var bytes = [UInt8](repeating: 0, count: 32768)
        while true {
            let n = Darwin.read(fd, &bytes, bytes.count)
            if n < 0 && errno == EINTR { continue }
            if n < 0 && errno == EAGAIN { break }
            guard n > 0, buffer.count + n <= 8 * 1024 * 1024 else { failed(); return }
            if buffer.isEmpty {
                incoming = uptime
                incomingWall = Date().timeIntervalSinceReferenceDate
            }
            buffer.append(contentsOf: bytes.prefix(n))
        }
        // nettop flushes individual lines, with one header per interval.
        // Coalesce the burst and reject incomplete or merged samples.
        flush?.cancel()
        let request = DispatchWorkItem { [weak self] in self?.finishBlock() }
        flush = request
        queue.asyncAfter(deadline: .now() + .milliseconds(110), execute: request)
    }

    private func finishBlock() {
        guard active, child != nil, buffer.last == 10 else { return }
        let block = String(decoding: buffer, as: UTF8.self)
        buffer.removeAll(keepingCapacity: true)
        let time = incoming, wall = incomingWall
        guard block.hasPrefix(TrafficParser.header) else { return }
        if baseline {
            // The first snapshot may arrive mid-second. The first full rate
            // uses the time since launch, never the initial lifetime counters.
            baseline = false
            return
        }
        let dt = time - lastFrame
        guard (0.35 ... 3.5).contains(dt), abs((wall - lastWall) - dt) < 0.5 else {
            failed(); return
        }
        if checkedProxyAt == 0 || time - checkedProxyAt > 10 {
            proxyPorts = LocalProxy.ports()
            checkedProxyAt = time
        }
        guard let frame = TrafficParser.parse(block, proxyPorts: proxyPorts, resolver: resolver) else {
            failed(); return
        }
        lastFrame = time
        lastWall = wall
        history.append(frame, duration: dt)
        state = "live"
        retryDelay = 2
        publish()
    }
}
