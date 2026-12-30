import Foundation
import CryptoKit

/// Resolve names while a task exists. A stored rank must never depend on who
/// owns that PID later. Paths are used transiently to distinguish namesakes.
final class PythonTaskResolver {
    private struct Item {
        let start: UInt64
        let image: UUID
        let label: PythonTask?
        let expires: Int
    }
    private var cache = [Int32:Item]()
    private var cycle = 0
    private let read: (Int32) -> PythonInvocation?
    private let validate: (Int32,ProcessCounters) -> Bool
    init(read: @escaping (Int32)->PythonInvocation? = { PythonInvocation.read(pid:$0) },
         validate: @escaping (Int32,ProcessCounters)->Bool = { pid,expected in
             guard let info=SystemProcessReader.counters(pid) else { return false }
             return info.ri_proc_start_abstime == expected.start && UUID(uuid:info.ri_uuid) == expected.image
         }) {
        self.read=read
        self.validate=validate
    }

    func resolve(_ records:[Int32:ProcessCounters]) -> [Int32:PythonTask] {
        cycle += 1
        var next=[Int32:Item]()
        var active=Set<Int32>()
        func resolvePID(_ pid:Int32) -> PythonTask? {
            if let ready=next[pid] { return ready.label }
            guard let record=records[pid], PythonInvocation.isPython(record.name),
                  active.count<8, active.insert(pid).inserted else { return nil }
            defer { active.remove(pid) }
            let prior=cache[pid].flatMap { old in
                old.start==record.start && old.image==record.image ? old : nil
            }
            if let prior, prior.expires>cycle {
                next[pid]=prior
                return prior.label
            }
            var task:PythonTask?
            if let launch=read(pid), validate(pid,record) {
                var parent:PythonTask?
                if launch.kind == .worker || launch.kind == .tracker,
                   let pp=launch.parent, let source=records[pp], source.start<=record.start {
                    parent=resolvePID(pp)
                }
                // A worker or tracker can outlive its parent. Keep an
                // established identity only while this OS task is unchanged.
                if parent == nil, launch.kind == .worker || launch.kind == .tracker,
                   let old=prior?.label, old.kind==launch.kind.rawValue,
                   !(old.projectID ?? "").isEmpty {
                    task=old
                } else {
                    task=Self.label(for:launch,parent:parent)
                }
            }
            next[pid]=Item(start:record.start,image:record.image,label:task,
                           expires:cycle+(task==nil || task?.kind=="unknown" ? 2 : 8))
            return task
        }
        var result=[Int32:PythonTask]()
        for (pid,record) in records {
            guard let first=record.name.utf8.first, first==80 || first==112 else { continue }
            if let task=resolvePID(pid) { result[pid]=task }
        }
        cache=next
        return result
    }

    static func label(for launch:PythonInvocation,parent:PythonTask?=nil) -> PythonTask? {
        let target=launch.target
        let script:String
        switch launch.kind {
        case .script:
            guard let path=target, !path.contains("://"), !path.contains("\n"),
                  let name=safeName((path as NSString).lastPathComponent) else { return nil }
            script=name
        case .module:
            guard let name=target, name.allSatisfy({ $0.isLetter || $0.isNumber || "._-".contains($0) }),
                  let clean=safeName(name) else { return nil }
            script=clean
        case .inline: script="内联代码 (-c)"
        case .interactive: script="交互式 Python"
        case .stdin: script="标准输入"
        case .worker: script=parent?.script ?? "Python 子进程"
        case .tracker: script="multiprocessing.resource_tracker"
        case .unknown: script="未识别入口"
        }
        let project: String, groupID: String, projectID: String
        if (launch.kind == .worker || launch.kind == .tracker), let parent,
           !parent.project.isEmpty {
            project=parent.project
            projectID=parent.projectID ?? ""
            groupID=launch.kind == .worker ? (parent.groupID ?? "") : ""
        } else {
            let cwd = launch.cwd.flatMap { absolutePath($0) }
            let file = launch.kind == .script ? target.flatMap { absolutePath($0, relativeTo:cwd) } : nil
            let source=projectLocation(file:file,cwd:cwd,interpreter:launch.interpreter)
            project=source?.name ?? ""
            projectID=source.map { token(for:$0,kind:"project",target:"") } ?? ""
            if let source, let file {
                groupID=token(for:source,kind:"script",target:file)
            } else if let source, launch.kind == .module {
                groupID=token(for:source,kind:"module",target:script)
            } else { groupID="" }
        }
        if launch.kind == .unknown && project.isEmpty { return nil }
        return PythonTask(script:script,project:project,kind:launch.kind.rawValue,groupID:groupID,projectID:projectID)
    }

    private struct Project {
        let name: String
        let root: String
    }
    // All rankings for a given sample share one key. The key never leaves the
    // process. Replay compares recorded tokens without accessing old paths.
    private static let groupKey=SymmetricKey(size:.bits256)
    private static func token(for project:Project,kind:String,target:String) -> String {
        let identity=[project.root,kind,target].joined(separator:"\0").precomposedStringWithCanonicalMapping
        let code=HMAC<SHA256>.authenticationCode(for:Data(identity.utf8),using:groupKey)
        return code.prefix(12).map { String(format:"%02x",$0) }.joined()
    }
    private static func safeName(_ raw:String) -> String? {
        let value=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !value.isEmpty, value != ".", value != "..", !value.contains("/"),
              value.utf8.count<=1024, value.rangeOfCharacter(from:.controlCharacters)==nil else { return nil }
        return value
    }
    private static let skip: Set<String> = ["","/","Users","home","opt","tmp","var","private",
        "Applications","Library","Application Support","Documents","Desktop","Downloads","System",
        "usr","bin","sbin","local","Cellar","site-packages","dist-packages","lib","libexec","src",
        "scripts","script","tools","examples","tests","work","outputs","Projects","projects","repos","Resources","Contents","MacOS",
        "code","venv",".venv","env",".env",".runtime","miniconda3","anaconda3","Python.framework"]
    // Treat paths from process metadata strictly as strings. Filesystem-based
    // standardization, repository probes and reading manifests can all touch
    // a protected folder, a network share or an on-demand cloud file.
    private static func absolutePath(_ path: String, relativeTo cwd: String? = nil) -> String? {
        guard !path.isEmpty, path.hasPrefix("/") || cwd != nil else { return nil }
        var components = path.hasPrefix("/") ? [] : (cwd ?? "").split(separator:"/")
        for item in path.split(separator:"/") {
            switch item {
            case ".": continue
            case "..": _ = components.popLast()
            default: components.append(item)
            }
        }
        return "/" + components.joined(separator:"/")
    }

    private static let home = NSHomeDirectory()
    private static let boundaries: Set<String> = [
        "/", "/Users", "/home", "/opt", "/usr", "/System", "/private", "/Applications", "/Volumes", "/Network"
    ]
    private static func inferredFolder(_ base: String) -> Project? {
        guard !base.hasPrefix("/Volumes/"), !base.hasPrefix("/Network/") else { return nil }
        var path = base
        for _ in 0..<12 {
            guard !boundaries.contains(path), path != home else { break }
            let parent = (path as NSString).deletingLastPathComponent
            guard parent != "/Users", parent != "/home", parent != path else { break }
            let last = (path as NSString).lastPathComponent
            if !skip.contains(last), !last.hasPrefix("."), let name = safeName(last) {
                return Project(name:name,root:path)
            }
            path = parent
        }
        return nil
    }
    private static func projectLocation(file:String?,cwd:String?,interpreter:String?) -> Project? {
        if let file {
            let dir = (file as NSString).deletingLastPathComponent
            let parts = dir.split(separator:"/")
            if let i = parts.lastIndex(where:{ $0.hasSuffix(".app") }),
               let name = safeName(String(parts[i].dropLast(4))) {
                return Project(name:name,root:"/" + parts[...i].joined(separator:"/"))
            }
            if parts.last != "bin", !parts.contains("site-packages"), let project = inferredFolder(dir) {
                return project
            }
        }
        if let cwd, let project = inferredFolder(cwd) { return project }
        if let interpreter, let path = absolutePath(interpreter) {
            let bin = (path as NSString).deletingLastPathComponent as NSString
            let env = bin.deletingLastPathComponent as NSString
            if bin.lastPathComponent == "bin", [".venv","venv",".runtime",".env"].contains(env.lastPathComponent) {
                return inferredFolder(env.deletingLastPathComponent)
            }
        }
        return nil
    }
}
