import Foundation
import SystemConfiguration
import Darwin

/// Only consider enabled loopback proxy listeners. Do not resolve hostnames.
enum LocalProxy {
    static func ports() -> Set<UInt16> {
        guard let config = SCDynamicStoreCopyProxies(nil) as? [String: Any] else { return [] }
        return ports(in: config)
    }
    static func ports(in config: [String: Any]) -> Set<UInt16> {
        var result = Set<UInt16>()
        for key in ["HTTP", "HTTPS", "SOCKS"] {
            guard (config[key + "Enable"] as? NSNumber)?.boolValue == true,
                  let server = config[key + "Proxy"] as? String,
                  let value = config[key + "Port"] as? NSNumber, let port = UInt16(value.stringValue),
                  port != 0 else { continue }
            let host = server.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
            var ipv4 = in_addr()
            if ["localhost", "localhost.", "::1", "0:0:0:0:0:0:0:1"].contains(host) ||
                (inet_pton(AF_INET, host, &ipv4) == 1 && UInt32(bigEndian: ipv4.s_addr) >> 24 == 127) {
                result.insert(port)
            }
        }
        return result
    }
}
