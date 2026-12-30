import Darwin
import Foundation

/// A transient launch description. Never persist this struct or its paths.
/// Only the script/module and project basenames belong in a rank snapshot.
struct PythonInvocation {
    enum Kind: String {
        case script, module, inline, stdin, interactive, worker, tracker, unknown
    }
    let kind: Kind
    let target: String?
    let cwd: String?
    let parent: Int32?
    let interpreter: String?

    static func isPython(_ name: String) -> Bool {
        let base = (name as NSString).lastPathComponent.lowercased()
        guard base.hasPrefix("python") || base.hasPrefix("pypy") else { return false }
        var rest = base.dropFirst(base.hasPrefix("python") ? 6 : 4)
        if rest.isEmpty { return true }
        if rest.last == "t" || rest.last == "d" { rest = rest.dropLast() }
        let parts = rest.split(separator: ".", omittingEmptySubsequences: false)
        return !rest.isEmpty && parts.allSatisfy { !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }
    }

    private static let argLimit: Int = {
        var key: [Int32] = [CTL_KERN, KERN_ARGMAX]
        var limit: Int32 = 0, size = MemoryLayout<Int32>.size
        if sysctl(&key, 2, &limit, &size, nil, 0) == 0 && (4096...16_777_216).contains(limit) {
            return Int(limit)
        }
        return 1_048_576
    }()

    static func read(pid: Int32) -> PythonInvocation? {
        guard pid > 0 else { return nil }
        var info = proc_bsdshortinfo()
        let bsdSize = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        // Only inspect launch metadata for a Python process owned by this user.
        let uid = getuid()
        guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, bsdSize) == bsdSize,
              info.pbsi_pid == UInt32(pid), info.pbsi_uid == uid, info.pbsi_ruid == uid else { return nil }
        let parent = Int32(exactly: info.pbsi_ppid)
        var paths = proc_vnodepathinfo()
        var cwd: String?
        let pathsSize = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        if proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &paths, pathsSize) == pathsSize {
            let path = withUnsafeBytes(of: &paths.pvi_cdir.vip_path) { bytes in
                String(bytes: bytes.prefix(while: { $0 != 0 }), encoding: .utf8)
            }
            if let path, path.hasPrefix("/") { cwd = path }
        }
        // KERN_PROCARGS2 also contains data after argv. Keep the buffer local,
        // parse only the interpreter switches and launch target, then clear it.
        var key = [CTL_KERN, KERN_PROCARGS2, pid]
        let storage = UnsafeMutableRawPointer.allocate(byteCount: argLimit, alignment: 8)
        var length = argLimit
        defer {
            memset(storage, 0, min(argLimit, length))
            storage.deallocate()
        }
        guard sysctl(&key, 3, storage, &length, nil, 0) == 0, length <= argLimit else {
            return (cwd != nil || parent != nil)
                ? Self(kind:.unknown, target:nil, cwd:cwd, parent:parent, interpreter:nil) : nil
        }
        return parse(UnsafeRawBufferPointer(start: storage, count: length), cwd:cwd, parent:parent)
    }

    // Format: native argc, executable path, NUL padding, then NUL-separated argv.
    // Stop at argc even when the launch arguments are incomplete or empty.
    static func parse(_ bytes: UnsafeRawBufferPointer, cwd: String? = nil, parent: Int32? = nil) -> PythonInvocation? {
        guard bytes.count > 4 else { return nil }
        var remaining = Int(bytes.loadUnaligned(as: Int32.self))
        guard remaining > 0 && remaining <= bytes.count-4 else { return nil }
        var pos = 4
        guard let executableEnd = bytes[pos...].firstIndex(of: 0) else { return nil }
        pos = executableEnd + 1
        while pos < bytes.count && bytes[pos] == 0 { pos += 1 }
        func take() -> Slice<UnsafeRawBufferPointer>? {
            guard remaining > 0, pos < bytes.count, let end = bytes[pos...].firstIndex(of: 0) else { return nil }
            remaining -= 1
            defer { pos = end+1 }
            return bytes[pos..<end]
        }
        func label(_ value: Slice<UnsafeRawBufferPointer>?) -> String? {
            guard let value, !value.isEmpty, value.count <= 4096,
                  let text = String(bytes:value,encoding:.utf8),
                  text.rangeOfCharacter(from:.controlCharacters) == nil else { return nil }
            return text
        }
        guard let argv0 = take() else { return nil }
        let interpreter = label(argv0)
        func result(_ kind: Kind, _ target: String? = nil) -> Self {
            Self(kind:kind, target:target, cwd:cwd, parent:parent, interpreter:interpreter)
        }
        func script(_ raw: Slice<UnsafeRawBufferPointer>) -> Self {
            if raw.elementsEqual("-".utf8) { return result(.stdin) }
            guard let text = label(raw) else { return result(.unknown) }
            return result(.script, text)
        }
        func module(_ raw: Slice<UnsafeRawBufferPointer>) -> Self {
            guard let text = label(raw), text.count <= 256, !text.hasPrefix("-"),
                  text.allSatisfy({ $0.isLetter || $0.isNumber || "._-".contains($0) }) else { return result(.unknown) }
            if text == "multiprocessing.spawn" || text == "multiprocessing.forkserver" { return result(.worker) }
            if text == "multiprocessing.resource_tracker" { return result(.tracker) }
            return result(.module, text)
        }
        func inline(_ raw: Slice<UnsafeRawBufferPointer>) -> Self {
            // Identify known Python bootstrap commands using bounded prefixes.
            // Do not decode the Python code or examine arbitrary user arguments.
            let head = raw.prefix(128).drop(while: { $0 == 32 || $0 == 9 })
            if head.starts(with:"from multiprocessing.spawn import spawn_main".utf8)
                || head.starts(with:"from multiprocessing.forkserver import main".utf8) { return result(.worker) }
            if head.starts(with:"from multiprocessing.resource_tracker import main".utf8)
                || head.starts(with:"from multiprocessing.semaphore_tracker import main".utf8) { return result(.tracker) }
            return result(.inline)
        }
        while remaining > 0 {
            guard let token = take(), !token.isEmpty else { return result(.unknown) }
            if token.first != 45 || token.count == 1 { return script(token) }
            if token.elementsEqual("--".utf8) {
                if remaining == 0 { return result(.interactive) }
                guard let file = take() else { return result(.unknown) }
                return script(file)
            }
            if token.starts(with:"--".utf8) {
                if token.elementsEqual("--check-hash-based-pycs".utf8) {
                    guard take() != nil else { return result(.unknown) }
                } else if !token.starts(with:"--check-hash-based-pycs=".utf8) { return result(.unknown) }
                continue
            }
            var flags = token.dropFirst()
            while let option = flags.first {
                flags = flags.dropFirst()
                if option == 99 || option == 109 { // -c code or -m module, including -um and -cCODE.
                    guard let argument = flags.isEmpty ? take() : flags else { return result(.unknown) }
                    return option == 99 ? inline(argument) : module(argument)
                }
                if option == 87 || option == 88 || option == 81 { // -W, -X, Python 2 -Q.
                    if flags.isEmpty && take() == nil { return result(.unknown) }
                    break
                }
                guard "bBdEhiIOPqRsStuUvVx3".utf8.contains(option) else { return result(.unknown) }
            }
        }
        return result(.interactive)
    }
}
