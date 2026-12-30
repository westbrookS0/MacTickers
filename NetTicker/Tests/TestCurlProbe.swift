import Darwin
import Foundation

@main struct TestCurlProbe {

    private static let publicFile = "https://github.com/example/demo/releases/download/v1.0/demo.zip"
    private static func parse(_ options: [String], _ env: [String] = []) -> CurlProbe.Launch {
        let args = ["curl"] + options
        var count = Int32(args.count)
        var data = withUnsafeBytes(of: &count) { Array($0) }
        data += Array("/usr/bin/curl".utf8) + [0, 0, 0]
        for arg in args + env { data += Array(arg.utf8) + [0] }
        data.append(0)
        return data.withUnsafeBytes { CurlProbe.parse($0)! }
    }

    private static func testPrivacy() {
        let id = "01234567-89AB-4CDE-8FAB-0123456789AB"
        let good = parse(["-q", "--retry", "2", "--proto", "=https", "-C", "-", "-L", "-o", "out.zip", publicFile],
                         ["IGNORED=CODEX_THREAD_ID=" + id, "CODEX_THREAD_ID=" + id])
        precondition(good.threadID == id.lowercased() && good.host == "github.com")
        precondition(good.remoteName == "demo.zip" && good.safeURL?.absoluteString == publicFile)
        precondition(parse(["-qO",publicFile], ["CODEX_THREAD_ID=not-a-uuid"]).threadID == nil)
        precondition(parse(["-qO",publicFile], ["NOT_CODEX_THREAD_ID=" + id]).threadID == nil)
        precondition(parse(["-qO",publicFile]).safeURL != nil)
        precondition(parse(["-q", "--url", "https://nodejs.org/dist/v22.1.0/node-v22.1.0.pkg"]).safeURL != nil)
        precondition(parse(["--disable", "https://www.python.org/ftp/python/3.13.2/python-3.13.2.tar.xz"]).safeURL != nil)
        let uuid = "01234567-89ab-4cde-8fab-0123456789ab"
        let apple = "https://updates.cdn-apple.com/2026Winter/012-3456/abc/" + uuid + "/UniversalMac_15.6_24F20_Restore.ipsw"
        precondition(parse(["-q","--continue-at","-","-o","install.ipsw","--write-out","%{size_download}",apple]).safeURL != nil)
        for args in [
            ["-O", publicFile], ["-q","-u","placeholder",publicFile],
            ["-q","--header","X-Example: placeholder",publicFile],
            ["-q","-HExample:placeholder",publicFile], ["-q","--config","test",publicFile],
            ["-q","--request","POST",publicFile], ["-q","-d","test",publicFile],
            ["-q","-Ttest.bin",publicFile], ["-q","-I",publicFile], ["-q","--parallel",publicFile],
            ["-q","--cookie","test",publicFile], ["-q", publicFile, publicFile],
            ["-q",publicFile,"--header","test"], ["-q",publicFile,"--request=POST"],
            ["-q","--netrc",publicFile], ["-q","--proxy","127.0.0.1",publicFile]
        ] { precondition(parse(args).safeURL == nil) }
        let rejected = [
            publicFile + "?query=one", publicFile + "#test", publicFile + "?",
            publicFile.replacingOccurrences(of: "https:", with: "http:"),
            publicFile.replacingOccurrences(of: "github.com", with: "github.com:443"),
            publicFile.replacingOccurrences(of: "github.com", with: "alice@example.com"),
            publicFile.replacingOccurrences(of: "github.com", with: "alice@github.com"),
            publicFile.replacingOccurrences(of: "github.com", with: "github.com.example.org"),
            publicFile.replacingOccurrences(of: "github.com", with: "127.0.0.1"),
            publicFile.replacingOccurrences(of: "github.com", with: "localhost"),
            publicFile.replacingOccurrences(of: "github.com", with: "192.168.1.1"),
            publicFile.replacingOccurrences(of: "v1.0", with: "token-value"),
            publicFile.replacingOccurrences(of: "v1.0", with: "%74est"),
            publicFile.replacingOccurrences(of: "v1.0", with: ".."),
            publicFile.replacingOccurrences(of: "v1.0", with: String(repeating:"a", count:32)),
            publicFile.replacingOccurrences(of: "demo.zip", with: "secret.zip"),
            "https://nodejs.org/dist/index.html", "https://github.com/owner/repo/not-release/test.zip"
        ]
        for value in rejected { precondition(parse(["-q","-o","test",value]).safeURL == nil) }
        let multiple = parse(["-q", publicFile, apple])
        precondition(multiple.multiple && multiple.remoteName == nil && multiple.host == nil)
        let secret = parse(["-q", "https://example.org/private-token.zip?test=data"])
        precondition(secret.host == "example.org" && secret.remoteName == nil && secret.safeURL == nil)
        var invalid = [UInt8](repeating: 0, count: 13)
        invalid[0] = 1
        precondition(invalid.withUnsafeBytes { CurlProbe.parse($0) == nil })
    }

    private static func testOutput() {
        let cwd = "/private/tmp/test"
        let out = CurlProbe.OpenFile(fd: 3, path: cwd + "/demo.zip", bytes: 8421)
        precondition(out.sameFile(as: .init(fd: 3, path: out.path, bytes: out.bytes + 1)))
        precondition(!out.sameFile(as: .init(fd: 3, path: out.path, bytes: out.bytes, inode: 42)))
        precondition(!out.sameFile(as: .init(fd: 3, path: out.path, bytes: out.bytes, device: 7)))
        precondition(!out.sameFile(as: .init(fd: 4, path: out.path, bytes: out.bytes)))
        precondition(!out.sameFile(as: .init(fd: 3, path: cwd + "/changed", bytes: out.bytes)))
        let log = CurlProbe.OpenFile(fd: 4, path: cwd + "/log.txt", bytes: 3)
        let stdout = CurlProbe.OpenFile(fd: 1, path: cwd + "/stdout", bytes: 400)
        for args in [["-q", "-o", "demo.zip"], ["-q","--output",out.path], ["-q", "--output=demo.zip"],
                     ["-qfsSLo./demo.zip"], ["-q","-C-", "-O"], ["-q","--remote-name"],
                     ["-q","--output-dir",cwd,"--output","demo.zip"]] {
            let result = CurlProbe.choose([out,log,stdout], launch: parse(args + [publicFile]), cwd: cwd)
            precondition(result?.bytes == 8421 && result?.path == out.path)
        }
        for args in [["-q", "-o", "-"], ["-q"], ["-q","--output=-"]] {
            precondition(CurlProbe.choose([stdout,log], launch: parse(args + [publicFile]),cwd:cwd)?.fd == 1)
        }
        precondition(CurlProbe.choose([log],launch:parse(["-qO",publicFile]),cwd:cwd) == nil)
        precondition(CurlProbe.choose([],launch:parse(["-qO",publicFile]),cwd:cwd) == nil)
        precondition(CurlProbe.choose([out, log],launch:nil,cwd:cwd) == nil)
        precondition(CurlProbe.choose([out],launch:parse(["-qO",publicFile,publicFile]),cwd:cwd) == nil)
    }

    static func main() {
        testPrivacy()
        testOutput()
        print("PASS curl owner, descriptor choice, command options, privacy and origin checks")
        precondition(CurlProbe.inspect(getpid()) == nil)
        precondition(CurlProbe.startTime(getpid()) != nil)
        precondition(CurlProbe.inspect(0) == nil && CurlProbe.inspect(900000) == nil)
    }
}
