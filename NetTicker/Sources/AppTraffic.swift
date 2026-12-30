import Foundation

struct TrafficProcess: Hashable {
    let pid: Int32
    let tool: String
    let app: String
    let key: String
    let path: String?
    let relay: Bool
    var born: UInt64? = nil
}

struct TrafficAmount {
    var down = 0.0, up = 0.0
    mutating func add(_ other: TrafficAmount, scale: Double = 1) {
        down += other.down * scale
        up += other.up * scale
    }
}

typealias TrafficFrame = [TrafficProcess: TrafficAmount]

/// nettop -d emits an initial lifetime total, then one block of interval deltas
/// each second. Read socket rows, never add the process subtotal to its sockets.
enum TrafficParser {
    static let header = ",interface,bytes_in,bytes_out,"
    private static let relays: Set<String> = [
        "verge-mihomo", "verge-mihomo-al", "verge-mihomo-alpha", "mihomo", "mihomo-alpha",
        "clash", "clash-meta", "clash-premium", "sing-box", "xray", "v2ray", "ss-local",
        "sslocal", "surge", "surge helper", "surge network e", "surge network extension",
        "openvpn", "wireguard-go", "tailscaled", "tailscale", "cloudflare warp", "warp-svc"
    ]
    private static func port(_ endpoint: Substring) -> UInt16? {
        guard let separator = endpoint.lastIndex(where: { $0 == ":" || $0 == "." }) else { return nil }
        return UInt16(endpoint[endpoint.index(after: separator)...])
    }
    private struct LocalFlow {
        let pair: String
        let proxyPort: UInt16?
        let owner: TrafficProcess
        let bytes: TrafficAmount
    }

    static func parse(_ block: String, proxyPorts: Set<UInt16>, resolver: AppIdentityResolver) -> TrafficFrame? {
        var frame = TrafficFrame(), owner: TrafficProcess?, tag: (Int32, String)?
        var foundHeader = false, local = [LocalFlow]()
        var proxyPairs = Set<String>()
        for line in block.split(whereSeparator: { $0.isNewline }) {
            if line == header {
                guard !foundHeader else { return nil }
                foundHeader = true
                continue
            }
            guard foundHeader else { continue }
            let fields = line.split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count >= 5, fields.last?.isEmpty == true else { owner = nil; tag = nil; continue }
            let n = fields.count
            let first = fields[0]
            let isFlow = (first.hasPrefix("tcp") || first.hasPrefix("udp")) && first.contains("<->")
            if !isFlow {
                owner = nil
                tag = nil
                let title = fields.dropLast(4).joined(separator: ",")
                if let dot = title.lastIndex(of: "."), let pid = Int32(title[title.index(after: dot)...]), pid >= 0 {
                    tag = (pid, String(title[..<dot]))
                }
                continue
            }
            guard let (pid, name) = tag,
                  let down = UInt64(fields[n-3]), let up = UInt64(fields[n-2]),
                  down > 0 || up > 0, down < 1 << 50, up < 1 << 50 else { continue }
            let device = String(fields[n-4])
            let loopback = device.hasPrefix("lo")
            guard loopback || NetworkSampler.tier(device) > 0 ||
                    ["utun", "tun", "ipsec", "ppp", "tap"].contains(where: device.hasPrefix) else { continue }
            if owner == nil {
                let id = resolver.identify(pid: pid, name: name)
                owner = TrafficProcess(pid: pid, tool: id.process, app: id.name, key: id.key,
                                       path: id.appPath, relay: relays.contains(id.process.lowercased()) ||
                                       relays.contains(name.lowercased()),
                                       born: id.process == "curl" ? CurlProbe.startTime(pid) : nil)
            }
            guard let owner else { continue }
            let amount = TrafficAmount(down: Double(down), up: Double(up))
            if loopback {
                // Only proxy client legs are eligible. Unrelated IPC, local dev
                // servers and the mirrored proxy socket are never app traffic.
                guard let arrow = first.range(of: "<->"), let space = first.firstIndex(of: " "),
                      space < arrow.lowerBound else { continue }
                let proto = first[..<space]
                let source = first[first.index(after: space)..<arrow.lowerBound], target = first[arrow.upperBound...]
                guard port(source) != nil, let dest = port(target) else { continue }
                if owner.relay {
                    proxyPairs.insert("\(proto) \(target)<->\(source)")
                } else {
                    local.append(LocalFlow(pair: String(first), proxyPort: proto.hasPrefix("tcp") ? dest : nil,
                                           owner: owner, bytes: amount))
                }
            } else {
                frame[owner, default: TrafficAmount()].add(amount)
            }
        }
        guard foundHeader else { return nil }
        for flow in local where flow.proxyPort.map(proxyPorts.contains) == true || proxyPairs.contains(flow.pair) {
            frame[flow.owner, default: TrafficAmount()].add(flow.bytes)
        }
        return frame
    }
}

struct TrafficApp {
    let id: String, name: String
    var path: String?
    let relay: Bool
    var speed = TrafficAmount()
    var processes = TrafficFrame()
    func leading(_ upload: Bool) -> TrafficProcess? {
        processes.max { upload ? $0.value.up < $1.value.up : $0.value.down < $1.value.down }?.key
    }
    var packet: [String: Any] {
        let parts: [[String: Any]] = processes.map { (key, value) in
            var record: [String: Any] = ["pid": Int(key.pid), "tool": key.tool, "down": value.down, "up": value.up]
            if let born = key.born { record["born"] = String(born) }
            return record
        }
        return ["id": id, "name": name, "relay": relay, "down": speed.down, "up": speed.up, "processes": parts]
    }
}

struct TrafficResult {
    var state: String
    var span: Double = 0
    var rows = [TrafficApp]()
    func top(_ upload: Bool) -> [TrafficApp] {
        rows.filter { !$0.relay && (upload ? $0.speed.up : $0.speed.down) > 0 }
            .sorted { upload ? $0.speed.up > $1.speed.up : $0.speed.down > $1.speed.down }
    }
}

/// Time-weighted windows in RAM. Idle intervals contribute to the denominator.
/// A partial interval at the start is weighted by its overlap with the window.
struct TrafficHistory {
    private var frames = [(duration: Double, data: TrafficFrame)]()
    private var total: Double = 0
    mutating func append(_ frame: TrafficFrame, duration: Double) {
        guard duration.isFinite, duration > 0 else { return }
        frames.append((duration, frame))
        total += duration
        while let first = frames.first, total - first.duration >= 60 {
            total -= first.duration
            frames.removeFirst()
        }
    }

    func result(seconds: Int) -> TrafficResult {
        guard let newest = frames.last else { return TrafficResult(state: "starting") }
        let span = seconds == 1 ? newest.duration : min(Double(seconds), total)
        var amounts = TrafficFrame(), left = span
        for frame in frames.reversed() {
            if left <= 0.00001 { break }
            let weight = min(left, frame.duration) / (frame.duration * span)
            for (process, bytes) in frame.data { amounts[process, default: TrafficAmount()].add(bytes, scale: weight) }
            left -= frame.duration
        }
        var grouped = [String: TrafficApp]()
        for (owner, speed) in amounts {
            let id = (owner.relay ? "relay-" : "app-") + owner.key
            if grouped[id] == nil {
                grouped[id] = TrafficApp(id: id, name: owner.app, path: owner.path, relay: owner.relay)
            }
            if grouped[id]?.path == nil { grouped[id]?.path = owner.path }
            grouped[id]?.speed.add(speed)
            grouped[id]?.processes[owner] = speed
        }
        return TrafficResult(state: "live", span: span, rows: Array(grouped.values))
    }
}
