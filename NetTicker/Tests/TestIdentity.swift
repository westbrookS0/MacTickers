import Foundation
import Darwin

@main
struct TestIdentity {
    static func main() {
        let resolver = AppIdentityResolver()
        func resolve(_ path: String?, _ name: String = "") -> AppIdentity {
            AppIdentityResolver.resolve(path: path, fallback: name, pid: 21)
        }
        let chrome = resolve("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
        let helper = resolve("/Applications/Google Chrome.app/Contents/Frameworks/F/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper")
        precondition(chrome.key == helper.key && helper.process == "Google Chrome Helper")
        precondition(helper.appPath == "/Applications/Google Chrome.app")
        precondition(resolve(nil, "Google Chrome H").key == helper.key)
        precondition(resolve(nil, "Google Chrome H").appPath == nil)
        precondition(resolve("/usr/bin/curl").appPath == nil)
        for prefix in ["/home/test/Downloads", "/private/tmp", "/Volumes/Shared",
                       "/Applications/../private", "/Applications-copy", "/tmp/Applications"] {
            let app = resolve(prefix + "/Example.app/Contents/MacOS/Helper")
            precondition(app.name == "Example" && app.appPath == nil)
        }
        precondition(resolve("/System/Applications/Clock.app/Contents/MacOS/Clock").appPath != nil)
        precondition(resolve("/A.app/files/B.app/Contents/MacOS/worker").name == "B")
        precondition(resolve("/Applications/WeChat.app/Contents/MacOS/WeChatAppEx.app/Contents/MacOS/WeChatAppEx").name == "微信")
        precondition(resolve("/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex").name == "ChatGPT / Codex")
        let proxy = resolve("/Applications/Clash Verge.app/Contents/MacOS/verge-mihomo")
        precondition(proxy.process == "verge-mihomo" && proxy.name == "Clash Verge")
        precondition(resolve(nil, "verge-mihomo").key == proxy.key)
        precondition(resolve("/usr/bin/curl").name == "curl")
        precondition(resolve("/usr/sbin/mDNSResponder").process == "mDNSResponder")
        precondition(resolve("/usr/bin/python3").key != resolve("/usr/bin/curl").key)
        precondition(resolve(nil, "  /tmp/Tool\nName").name == "Tool Name")
        precondition(resolve(nil, "").name == "进程 21")
        precondition(resolver.identify(pid: -1, name: "wget").process == "wget")
        precondition(resolver.identify(pid: -1, name: "aria2c").process == "aria2c")
        let ownName = (CommandLine.arguments[0] as NSString).lastPathComponent
        precondition(resolver.identify(pid: getpid(), name: "unknown").process == ownName)
        let tool = resolve("/usr/bin/curl")
        let shell = resolve("/bin/zsh")
        let terminal = resolve("/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal")
        let codex = resolve("/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex")
        let chain: [Int32:Int32] = [12:11, 11:10, 10:9, 9:1]
        let ids: [Int32:AppIdentity] = [11:shell, 10:codex, 9:terminal]
        let child = AppIdentityResolver.withOwner(tool, pid: 12, parent: { chain[$0] }, identity: { ids[$0] })
        precondition(child.key == codex.key && child.process == "curl")
        precondition(child.appPath == "/Applications/ChatGPT.app")
        let reused = AppIdentityResolver.withOwner(tool, pid: 12, parent: { _ in 9 }, identity: { ids[$0] })
        precondition(reused.key == terminal.key && reused.process == "curl")
        let orphan = AppIdentityResolver.withOwner(tool, pid: 12, parent: { _ in 1 }, identity: { _ in codex })
        precondition(orphan.name == "curl")
        let inaccessible = AppIdentityResolver.withOwner(tool, pid: 12, parent: { _ in nil }, identity: { _ in codex })
        precondition(inaccessible.name == "curl")
        let cycle = AppIdentityResolver.withOwner(tool, pid: 12, parent: { $0 == 12 ? 11 : 12 }, identity: { _ in shell })
        precondition(cycle.name == "curl")
        let before = ProcessInfo.processInfo.systemUptime
        for _ in 0..<10000 { _ = resolver.identify(pid: getpid(), name: "unknown") }
        print("PASS 10000 lookups in", ProcessInfo.processInfo.systemUptime - before, "seconds")
    }
}
