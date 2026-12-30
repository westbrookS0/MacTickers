import Darwin
import Foundation

struct AppIdentity {
    let key: String
    let name: String
    let process: String
    let appPath: String?

    init(key: String, name: String, process: String, appPath: String? = nil) {
        self.key = key
        self.name = name
        self.process = process
        self.appPath = appPath
    }
}

/// For use on the traffic sampler's serial queue. appPath is only for local
/// icon lookup. Never inspect arguments or endpoints.
final class AppIdentityResolver {
    private var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
    private var cache = [String: AppIdentity]()

    func identify(pid: Int32, name: String) -> AppIdentity {
        guard let own = executableIdentity(pid) else {
            return Self.resolve(path: nil, fallback: name, pid: pid)
        }
        guard own.key.hasPrefix("exec:") else { return own }
        // A tool launched by an app may run under several shells. Resolve the
        // initiating app on every call: the same binary can have many owners.
        return Self.withOwner(own, pid: pid, parent: parentPID, identity: executableIdentity)
    }

    static func withOwner(_ tool: AppIdentity, pid: Int32, parent: (Int32) -> Int32?,
                          identity: (Int32) -> AppIdentity?) -> AppIdentity {
        var child = pid
        for _ in 0..<12 {
            guard let next = parent(child), next > 1, next != child,
                  let owner = identity(next) else { break }
            if owner.key.hasPrefix("app:") {
                return AppIdentity(key: owner.key, name: owner.name, process: tool.process, appPath: owner.appPath)
            }
            child = next
        }
        return tool
    }

    private func parentPID(_ pid: Int32) -> Int32? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        guard pid > 1, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_pid == UInt32(pid), info.pbi_uid == geteuid() else { return nil }
        return Int32(exactly: info.pbi_ppid)
    }

    private func executableIdentity(_ pid: Int32) -> AppIdentity? {
        // A PID may change owner or exec a new binary. Re-read its path on each
        // look-up and cache by executable path, not by PID or truncated name.
        guard pid > 0, proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0,
              let path = String(validatingUTF8: buffer), !path.isEmpty else { return nil }
        if let hit = cache[path] { return hit }
        let result = Self.resolve(path: path, fallback: "", pid: pid)
        if cache.count >= 512 { cache.removeAll(keepingCapacity: true) }
        cache[path] = result
        return result
    }

    private static func clean(_ value: String) -> String {
        let text = value.components(separatedBy: .controlCharacters).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(text.prefix(128))
    }

    static func resolve(path: String?, fallback: String, pid: Int32) -> AppIdentity {
        let parts = path?.split(separator: "/") ?? []
        let raw = parts.last.map(String.init) ?? (fallback as NSString).lastPathComponent
        let executable = clean(raw)
        let process = executable.isEmpty ? "进程 \(pid)" : executable
        // Use the outer app even for helpers several bundles deep.
        var app: String?, appPath: String?
        for (component, next) in zip(parts, parts.dropFirst()) where
            component.lowercased().hasSuffix(".app") && next == "Contents" {
            let title = clean(String(component.dropLast(4)))
            if !title.isEmpty, let path {
                app = title
                // Keep only ordinary installation locations for icon matching.
                // A running app can also live in Downloads, on a network volume,
                // or in another app's container. Never ask Finder to open it.
                let bundle = String(path[..<component.endIndex])
                let allowed = ["/Applications/", "/System/Applications/", "/System/Library/CoreServices/"]
                if allowed.contains(where: bundle.hasPrefix),
                   !bundle.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) {
                    appPath = bundle
                }
                break
            }
        }

        // Handle truncated nettop labels when a short-lived process has already
        // exited. The ChatGPT desktop bundle also embeds Codex and CodexCLI.
        let label: String
        var isApp = true
        switch app ?? process {
        case "Google Chrome", "Google Chrome H", "Google Chrome He", "Google Chrome Helper":
            label = "Google Chrome"
        case "WeChat", "WeChatAppEx", "WeChatAppEx Hel", "WeChatAppEx Helper":
            label = "微信"
        case "Clash Verge", "verge-mihomo", "verge-mihomo-al", "verge-mihomo-alpha", "clash-verge":
            label = "Clash Verge"
        case "ChatGPT", "Codex", "CodexCLI", "Codex (Aperitif", "Codex (Aperitif)", "codex":
            label = "ChatGPT / Codex"
        case "NetTicker": label = "网速行情"
        case "SystemTicker": label = "系统行情"
        default:
            label = app ?? process
            isApp = app != nil
        }
        let key = (isApp ? "app:" : "exec:") + label
        return AppIdentity(key: key, name: label, process: process, appPath: appPath)
    }
}
