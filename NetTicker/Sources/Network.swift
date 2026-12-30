import Darwin
import Foundation
import SystemConfiguration

struct NetworkReading {
    let rx: Int64
    let tx: Int64
    let interval: Double
    let connected: Bool
    let name: String
    let device: String
    let valid: Bool
}

/// Call from a single serial queue. Only interface names, flags, addresses for
/// link classification and aggregate byte counters are read. No probes are sent.
final class NetworkSampler {
    struct Counter {
        let index: UInt32
        let rx: UInt64
        let tx: UInt64
        let wide: Bool
    }

    struct Snapshot {
        let time: TimeInterval
        let wallTime: TimeInterval
        let links: [String: Counter]
    }

    private var previous: Snapshot?
    private var labels: [String: String] = [:]
    private var buffer = [UInt8](repeating: 0, count: 32 * 1024)

    func sample() -> NetworkReading {
        let links = activeLinks()
        let now = Snapshot(time: ProcessInfo.processInfo.systemUptime,
                           wallTime: Date().timeIntervalSinceReferenceDate, links: links)
        defer { previous = now }
        let devices = links.keys.sorted()
        if devices.contains(where: { labels[$0] == nil }) {
            updateLabels(for: devices)
        }
        let name: String
        if devices.isEmpty { name = "未连接" }
        else if devices.count > 1 { name = "多网卡" }
        else { name = labels[devices[0]] ?? "网络" }
        let delta = Self.difference(previous, now)
        return NetworkReading(rx: delta?.rx ?? 0, tx: delta?.tx ?? 0,
                              interval: delta?.interval ?? 0, connected: !links.isEmpty,
                              name: name, device: devices.joined(separator: " + "),
                              valid: delta != nil)
    }

    static func difference(_ earlier: Snapshot?, _ later: Snapshot)
        -> (rx: Int64, tx: Int64, interval: Double)? {
        guard let earlier, !later.links.isEmpty else { return nil }
        let dt = later.time - earlier.time
        // Uptime excludes sleep on macOS. Check wall time too, so the first
        // sample after wake or a clock correction establishes a new baseline.
        guard (0.1...4.0).contains(dt),
              abs((later.wallTime - earlier.wallTime) - dt) < 0.5,
              earlier.links.keys == later.links.keys else { return nil }
        var rx: Int64 = 0, tx: Int64 = 0
        for (device, current) in later.links {
            guard let old = earlier.links[device], old.index == current.index,
                  old.wide == current.wide, current.rx >= old.rx, current.tx >= old.tx,
                  let down = Int64(exactly: current.rx - old.rx),
                  let up = Int64(exactly: current.tx - old.tx),
                  down <= Int64.max - rx, up <= Int64.max - tx else { return nil }
            rx += down
            tx += up
        }
        return (rx, tx, dt)
    }

    private func updateLabels(for devices: [String]) {
        for device in devices {
            labels[device] = device.hasPrefix("pdp_ip") || device.hasPrefix("wwan") ? "蜂窝网络" : "网络"
        }
        guard let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else { return }
        for interface in interfaces {
            guard let device = SCNetworkInterfaceGetBSDName(interface) as String?,
                  let kind = SCNetworkInterfaceGetInterfaceType(interface) as String? else { continue }
            if kind == kSCNetworkInterfaceTypeIEEE80211 as String { labels[device] = "Wi-Fi" }
            else if kind == kSCNetworkInterfaceTypeEthernet as String { labels[device] = "以太网" }
            else if kind == kSCNetworkInterfaceTypeWWAN as String { labels[device] = "蜂窝网络" }
            else if kind == kSCNetworkInterfaceTypeBluetooth as String { labels[device] = "蓝牙网络" }
        }
    }

    // utun/tun, awdl, llw, bridge, loopback and VM adapters must not duplicate
    // the underlying physical traffic. Use VLAN/bond only without a physical IP.
    static func tier(_ device: String) -> Int {
        for prefix in ["en", "eth", "pdp_ip", "wwan", "bond", "vlan"] where device.hasPrefix(prefix) {
            let suffix = device.dropFirst(prefix.count)
            if !suffix.isEmpty && suffix.allSatisfy({ $0.isNumber }) {
                return (prefix == "bond" || prefix == "vlan") ? 2 : 1
            }
        }
        return 0
    }

    private static func usableAddress(_ address: UnsafeMutablePointer<sockaddr>) -> Bool {
        switch Int32(address.pointee.sa_family) {
        case AF_INET:
            guard address.pointee.sa_len >= MemoryLayout<sockaddr_in>.size else { return false }
            let host = UInt32(bigEndian: UnsafeRawPointer(address).loadUnaligned(as: sockaddr_in.self).sin_addr.s_addr)
            return host != 0 && host >> 24 != 127 && host >> 16 != 0xa9fe
        case AF_INET6:
            guard address.pointee.sa_len >= MemoryLayout<sockaddr_in6>.size else { return false }
            let host = UnsafeRawPointer(address).loadUnaligned(as: sockaddr_in6.self).sin6_addr
            return withUnsafeBytes(of: host) { bytes in
                if bytes[0] == 0xfe && bytes[1] & 0xc0 == 0x80 { return false }
                guard bytes[0] != 0xff else { return false }
                return bytes.dropLast().contains(where: { $0 != 0 }) || bytes[15] > 1
            }
        default: return false
        }
    }

    private func activeLinks() -> [String: Counter] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let head = list else { return [:] }
        defer { freeifaddrs(head) }
        var candidates = Set<String>()
        var narrow: [String: Counter] = [:]
        let required = UInt32(IFF_UP | IFF_RUNNING)
        for entry in sequence(first: head, next: { $0.pointee.ifa_next }) {
            let item = entry.pointee
            guard item.ifa_flags & required == required, let addr = item.ifa_addr,
                  let name = item.ifa_name else { continue }
            let device = String(cString: name)
            guard Self.tier(device) != 0 else { continue }
            if Int32(addr.pointee.sa_family) == AF_LINK, let data = item.ifa_data {
                let info = data.loadUnaligned(as: if_data.self)
                let index = if_nametoindex(name)
                guard index > 0 else { continue }
                narrow[device] = Counter(index: index, rx: UInt64(info.ifi_ibytes),
                                         tx: UInt64(info.ifi_obytes), wide: false)
            } else if Self.usableAddress(addr) {
                candidates.insert(device)
            }
        }
        guard let priority = candidates.map(Self.tier).min() else { return [:] }
        let wide = readWideCounters()
        var active: [String: Counter] = [:]
        for name in candidates where Self.tier(name) == priority {
            if let counter = narrow[name] {
                active[name] = wide[counter.index] ?? counter
            } else {
                active[name] = wide[if_nametoindex(name)]
            }
        }
        return active
    }

    /// NET_RT_IFLIST2 returns if_data64. If the call is unavailable, use the
    /// per-link getifaddrs counters and skip any reset/rollover interval.
    private func readWideCounters() -> [UInt32: Counter] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        while true {
            var size = buffer.count
            guard sysctl(&mib, UInt32(mib.count), &buffer, &size, nil, 0) == 0 else {
                guard errno == ENOMEM && buffer.count < 2 * 1024 * 1024 else { return [:] }
                buffer = [UInt8](repeating: 0, count: buffer.count * 2)
                continue
            }
            guard size <= buffer.count else { return [:] }
            return buffer.withUnsafeBytes { raw in
                var result: [UInt32: Counter] = [:], offset = 0
                while offset + 4 <= size {
                    let length = Int(raw.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                    guard length >= 4, offset + length <= size else { break }
                    if raw[offset + 3] == RTM_IFINFO2 && length >= MemoryLayout<if_msghdr2>.size {
                        let message = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                        let index = UInt32(message.ifm_index)
                        result[index] = Counter(index: index, rx: message.ifm_data.ifi_ibytes,
                                                tx: message.ifm_data.ifi_obytes, wide: true)
                    }
                    offset += length
                }
                return result
            }
        }
    }
}
