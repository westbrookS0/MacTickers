import Foundation
import Darwin

struct CurlJob {
    let pid: Int32
    /// Process birth time, in microseconds since the epoch.
    let start: UInt64
    let cwd: String
    let threadID: String?
    let file: CurlProbe.OpenFile?
    var output: String? { file?.path }
    var bytes: Int64? { file?.bytes }
    let remoteName: String?
    let host: String?
    /// Only an allowlisted public file. Never expose the original command line.
    let safeURL: URL?
}

enum CurlProbe {
    static func startTime(_ pid: Int32) -> UInt64? {
        var info = proc_bsdinfo()
        let n = Int32(MemoryLayout<proc_bsdinfo>.stride)
        guard pid > 1, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, n) == n,
              info.pbi_pid == UInt32(pid), info.pbi_uid == geteuid(), info.pbi_ruid == getuid(),
              info.pbi_start_tvsec > 0, info.pbi_start_tvusec < 1_000_000 else { return nil }
        return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
    }

    private static func isCurl(_ pid: Int32) -> Bool {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0,
              let path = String(validatingUTF8: buffer) else { return false }
        // Never trust a nettop label or argv[0]. Limit inspection to the system
        // binary and standard Homebrew installations, not arbitrary named files.
        if path == "/usr/bin/curl" { return true }
        for root in ["/opt/homebrew/Cellar/curl/", "/usr/local/Cellar/curl/"] where path.hasPrefix(root) {
            let parts = path.dropFirst(root.count).split(separator: "/")
            return parts.count == 3 && parts[1] == "bin" && parts[2] == "curl"
        }
        return false
    }

    static func inspect(_ pid: Int32) -> CurlJob? {
        guard let start = startTime(pid), isCurl(pid) else { return nil }
        var paths = proc_vnodepathinfo()
        let n = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        let cwd = proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &paths, n) == n
            ? filePath(&paths.pvi_cdir.vip_path) ?? "" : ""
        let launch = readLaunch(pid)
        let files = writableFiles(pid)
        let file = choose(files, launch: launch, cwd: cwd)
        guard isCurl(pid), startTime(pid) == start else { return nil }
        return CurlJob(pid: pid, start: start, cwd: cwd, threadID: launch?.threadID,
                       file: file, remoteName: launch?.remoteName, host: launch?.host,
                       safeURL: launch?.safeURL)
    }

    private static func filePath<T>(_ tuple: inout T) -> String? {
        withUnsafeBytes(of: &tuple) { bytes in
            guard let end = bytes.firstIndex(of: 0), end > 0, bytes[0] == 47,
                  let path = String(bytes: bytes[..<end], encoding: .utf8),
                  path.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
            return path
        }
    }

    struct OpenFile {
        let fd: Int32, path: String, bytes: Int64
        var device: UInt32 = 0
        var inode: UInt64 = 0

        func sameFile(as other: OpenFile) -> Bool {
            fd == other.fd && device == other.device && inode == other.inode && path == other.path
        }
    }

    // Query the already-open descriptor. Never stat the target by name or
    // reopen it: it may be in Downloads, on a mounted share, or replaced.
    static func writtenBytes(_ job: CurlJob) -> Int64? {
        guard let original = job.file, startTime(job.pid) == job.start, isCurl(job.pid),
              let current = openFile(job.pid, fd: original.fd), current.sameFile(as: original),
              startTime(job.pid) == job.start else { return nil }
        return current.bytes
    }

    private static func openFile(_ pid: Int32, fd: Int32) -> OpenFile? {
        var info = vnode_fdinfowithpath()
        let n = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
        guard proc_pidfdinfo(pid, fd, PROC_PIDFDVNODEPATHINFO, &info, n) == n,
              info.pfi.fi_openflags & UInt32(FWRITE) != 0,
              let path = filePath(&info.pvip.vip_path) else { return nil }
        let stat = info.pvip.vip_vi.vi_stat
        guard stat.vst_mode & S_IFMT == S_IFREG, stat.vst_nlink > 0, stat.vst_size >= 0 else { return nil }
        return OpenFile(fd: fd, path: path, bytes: stat.vst_size,
                        device: stat.vst_dev, inode: stat.vst_ino)
    }

    private static func writableFiles(_ pid: Int32) -> [OpenFile] {
        let size = MemoryLayout<proc_fdinfo>.stride
        let need = Int(proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0))
        guard need > 0, need < size * 4096 else { return [] }
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: need / size + 16)
        let capacity = fds.count * size
        let used = Int(proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(capacity)))
        guard used > 0, used < capacity else { return [] }
        var files = [OpenFile]()
        for fd in fds.prefix(used / size) where fd.proc_fdtype == PROX_FDTYPE_VNODE &&
            fd.proc_fd > 0 && fd.proc_fd != STDERR_FILENO {
            if let file = openFile(pid, fd: fd.proc_fd) { files.append(file) }
        }
        return files
    }

    // Return only a confirmed open file, never an unverified path from argv.
    static func choose(_ files: [OpenFile], launch: Launch?, cwd: String) -> OpenFile? {
        guard let launch else { return files.count == 1 ? files[0] : nil }
        guard !launch.multiple else { return nil }
        let name = launch.remoteOutput ? launch.remoteName : launch.output
        if name == "-" || (name == nil && !launch.remoteOutput) {
            return files.first { $0.fd == STDOUT_FILENO }
        }
        let outputs = files.filter { $0.fd > STDERR_FILENO }
        if let name, !name.isEmpty {
            let dir = launch.directory ?? ""
            let base = dir.hasPrefix("/") ? dir : (cwd as NSString).appendingPathComponent(dir)
            let path = name.hasPrefix("/") ? name : (base as NSString).appendingPathComponent(name)
            if path.hasPrefix("/") {
                // Match plain path components without resolving symlinks.
                let expected = "/" + path.split(separator: "/").filter { $0 != "." }.joined(separator: "/")
                if let file = outputs.first(where: { $0.path == expected }) { return file }
            }
            // /tmp vs /private/tmp and other aliases can differ from the kernel path.
            if outputs.count == 1,
               (outputs[0].path as NSString).lastPathComponent == (name as NSString).lastPathComponent {
                return outputs[0]
            }
        }
        return launch.serverName && outputs.count == 1 ? outputs[0] : nil
    }

    struct Launch {
        var threadID: String?, output: String?, directory: String?
        var remoteName: String?, host: String?, safeURL: URL?
        var remoteOutput = false, serverName = false, multiple = false
    }

    private static let argLimit: Int = {
        var key: [Int32] = [CTL_KERN, KERN_ARGMAX]
        var limit: Int32 = 0, count = MemoryLayout<Int32>.size
        guard sysctl(&key, 2, &limit, &count, nil, 0) == 0,
              (4096...16_777_216).contains(limit) else { return 1_048_576 }
        return Int(limit)
    }()

    private static func readLaunch(_ pid: Int32) -> Launch? {
        var key: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        let raw = UnsafeMutableRawPointer.allocate(byteCount: argLimit, alignment: 8)
        var length = argLimit
        defer {
            memset(raw, 0, argLimit)
            raw.deallocate()
        }
        guard sysctl(&key, 3, raw, &length, nil, 0) == 0, length <= argLimit else { return nil }
        return parse(UnsafeRawBufferPointer(start: raw, count: length))
    }

    // Keep the kernel buffer local. Skip unrelated environment values as bytes,
    // ignore header/authentication arguments and never retain unsanitized URLs.
    static func parse(_ raw: UnsafeRawBufferPointer) -> Launch? {
        guard raw.count > 4 else { return nil }
        let argc = Int(raw.loadUnaligned(as: Int32.self))
        guard (1...8192).contains(argc), let end = raw[4...].firstIndex(of: 0) else { return nil }
        var pos = end + 1, remaining = argc
        while pos < raw.count && raw[pos] == 0 { pos += 1 }
        func next() -> Slice<UnsafeRawBufferPointer>? {
            guard remaining > 0, pos < raw.count, let e = raw[pos...].firstIndex(of: 0) else { return nil }
            defer { pos = e + 1; remaining -= 1 }
            return raw[pos..<e]
        }
        func string(_ arg: Slice<UnsafeRawBufferPointer>?) -> String? {
            guard let arg, arg.count <= 8192,
                  let value = String(bytes: arg, encoding: .utf8),
                  value.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
            return value
        }
        guard next() != nil else { return nil }
        var launch = Launch(), seen = 0, clear = false, options = true, outputs = 0
        func source(_ value: String?) {
            seen += 1
            guard let value, seen == 1, let parts = URLComponents(string: value),
                  let scheme = parts.scheme?.lowercased(), ["https","http"].contains(scheme),
                  let host = parts.host?.lowercased(), validHost(host) else { clear = false; return }
            launch.host = host
            let file = String(parts.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false).last ?? "")
            if validFile(file) { launch.remoteName = file }
            if clear, scheme == "https", parts.user == nil, parts.password == nil, parts.port == nil,
               parts.query == nil, parts.fragment == nil, parts.percentEncodedHost == host,
               publicFile(host: host, path: parts.percentEncodedPath), let url = parts.url,
               url.absoluteString == value { launch.safeURL = url }
        }
        while remaining > 0 {
            guard let arg = string(next()) else { return nil }
            if !options || !arg.hasPrefix("-") { source(arg); continue }
            if arg == "--" { options = false; continue }
            if arg.hasPrefix("--") {
                let pair = arg.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                let flag = String(pair[0])
                func value() -> String? { pair.count == 2 ? String(pair[1]) : string(next()) }
                func skip() { if pair.count == 1 && next() == nil { clear = false } }
                switch flag {
                case "--disable": clear = remaining == argc - 2 && pair.count == 1
                case "--url": source(value())
                case "--output": outputs += 1; launch.output = value()
                case "--output-dir": launch.directory = value()
                case "--remote-name": outputs += 1; launch.remoteOutput = true
                case "--remote-header-name": launch.serverName = true; clear = false
                case "--fail", "--silent", "--show-error", "--location", "--retry-all-errors",
                     "--retry-connrefused", "--no-progress-meter", "--progress-bar", "--create-dirs",
                     "--ipv4", "--ipv6", "--remote-time", "--http1.1", "--http2", "--globoff":
                    if pair.count != 1 { clear = false }
                case "--proto", "--proto-redir", "--connect-timeout", "--max-time", "--speed-time",
                     "--speed-limit", "--retry", "--retry-delay", "--retry-max-time", "--limit-rate",
                     "--continue-at", "--write-out", "--max-redirs", "--max-filesize": skip()
                case "--header", "--proxy-header", "--user", "--proxy-user", "--data", "--data-raw",
                     "--data-urlencode", "--data-binary", "--form", "--request", "--cookie", "--referer",
                     "--cookie-jar", "--proxy", "--upload-file", "--user-agent", "--dump-header",
                     "--config", "--cert", "--key", "--resolve", "--connect-to", "--url-query":
                    clear = false; skip()
                case "--next", "--parallel": launch.multiple = true; clear = false
                default: clear = false
                }
            } else {
                var flags = arg.dropFirst()
                while let flag = flags.first {
                    flags.removeFirst()
                    if flag == "q" && remaining == argc - 2 && flags.count == arg.count - 2 {
                        clear = true
                    } else if flag == "O" { outputs += 1; launch.remoteOutput = true }
                    else if flag == "J" { launch.serverName = true; clear = false }
                    else if flag == "o" {
                        outputs += 1
                        launch.output = flags.isEmpty ? string(next()) : String(flags)
                        break
                    } else if "CwmYyHDuUxbAedFTXEKr".contains(flag) {
                        if !"CwmYy".contains(flag) { clear = false }
                        if flags.isEmpty && next() == nil { clear = false }
                        break
                    } else if !"fLsS#46Rg".contains(flag) { clear = false }
                }
            }
        }
        if seen > 1 || outputs > 1 { launch.multiple = true }
        if launch.multiple { launch.host = nil; launch.remoteName = nil }
        if !clear || launch.multiple || seen != 1 { launch.safeURL = nil }
        let prefix = "CODEX_THREAD_ID=".utf8
        while pos < raw.count, let e = raw[pos...].firstIndex(of: 0), e > pos {
            if e - pos == prefix.count + 36, raw[pos..<e].starts(with: prefix),
               let token = String(bytes: raw[(pos + prefix.count)..<e], encoding: .utf8),
               let id = UUID(uuidString: token) {
                launch.threadID = id.uuidString.lowercased()
                break
            }
            pos = e + 1
        }
        return launch
    }

    private static func validHost(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        return value.count <= 253 && parts.count >= 2 && parts.last?.first?.isLetter == true &&
            !["local", "internal", "localhost", "lan", "home"].contains(String(parts.last ?? "")) &&
            parts.allSatisfy { !$0.isEmpty && $0.count <= 63 && $0.first != "-" && $0.last != "-" &&
                $0.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 } }
    }

    private static func validFile(_ file: String) -> Bool {
        guard !file.hasPrefix("."), file.count <= 160, file.contains("."),
              file.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) ||
                (48...57).contains($0) || [45, 46, 95, 44].contains($0) }) else { return false }
        return !sensitive(file)
    }

    private static func sensitive(_ text: String) -> Bool {
        let lower = text.lowercased()
        return ["token", "password", "secret", "apikey", "api_key", "credential", "signature", "session",
                "bearer", "private", "oauth", "authkey", "access_key", "accesskey", "signed", "jwt", "ghp_"]
            .contains(where: lower.contains) ||
            text.range(of: "[0-9a-fA-F]{24,}|[A-Za-z0-9_-]{40,}", options: .regularExpression) != nil
    }

    // A query-free URL can still contain a capability in its path. Allow
    // only known release hosts and static artifacts, never arbitrary origins.
    private static let staticHosts: Set<String> = [
        "www.python.org", "nodejs.org", "go.dev", "dl.google.com", "download.docker.com",
        "repo.maven.apache.org", "archive.apache.org", "downloads.apache.org", "dlcdn.apache.org",
        "ftp.gnu.org", "download.jetbrains.com", "releases.llvm.org", "download.blender.org",
        "cdn.kernel.org", "releases.ubuntu.com", "download.swift.org", "swcdn.apple.com",
        "secure-appldnld.apple.com", "appldnld.apple.com", "github.com"
    ]
    private static let extensions: Set<String> = [
        "zip", "tar", "gz", "tgz", "xz", "bz2", "7z", "zst", "dmg", "pkg", "ipsw", "iso",
        "bin", "img", "whl", "jar", "deb", "rpm", "exe", "msi", "pdf", "xip"
    ]

    private static func publicFile(host: String, path: String) -> Bool {
        let p = path.components(separatedBy: "/")
        guard p.count >= 2, p[0].isEmpty, let file = p.last, validFile(file),
              extensions.contains((file as NSString).pathExtension.lowercased()) else { return false }
        let apple = host == "updates.cdn-apple.com"
        if apple {
            guard p.count == 6, p[1].hasPrefix("20"), UUID(uuidString: p[4]) != nil,
                  file.lowercased().hasSuffix("_restore.ipsw") else { return false }
        } else {
            guard staticHosts.contains(host) else { return false }
            if host == "github.com" {
                guard p.count == 7, p[3] == "releases", p[4] == "download" else { return false }
            }
        }
        for (i, part) in p.enumerated() where i > 0 && i < p.count - 1 {
            if apple && i == 4 { continue }  // public catalog identifier
            guard (1...80).contains(part.count), !part.hasPrefix("."), !sensitive(part),
                  part.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) ||
                    (48...57).contains($0) || [45, 46, 95, 44].contains($0) }) else { return false }
        }
        return true
    }
}
