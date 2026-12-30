import Foundation
import SQLite3

/// Test fixtures are isolated from the user's Codex state and never make requests.
@main enum TestCodexLookup {
    static func database(_ path: URL, _ sql: String) {
        var db: OpaquePointer?
        precondition(sqlite3_open(path.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
    }

    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let state = root.appendingPathComponent("state_5.sqlite")
        let history = root.appendingPathComponent("thread_history_1.sqlite")
        let task = UUID().uuidString.lowercased(), second = UUID().uuidString.lowercased()
        let lookup = CodexLookup(root: root)
        let url = URL(string: "https://cdn.example.org/releases/File.zip")!
        func resolve(_ id: String? = nil, _ remote: URL? = nil) -> CodexMatch? {
            lookup.lookup(threadID: id, cwd: "/projects/release", output: "/projects/release/download",
                          remoteName: "File.zip", host: "cdn.example.org", safeURL: remote)
        }
        precondition(resolve() == nil)
        precondition(!FileManager.default.fileExists(atPath: state.path))
        database(state, """
            CREATE TABLE threads(id TEXT PRIMARY KEY, name TEXT, archived INT, cwd TEXT);
            INSERT INTO threads VALUES('\(task)','Download test',0,'/projects/release');
            INSERT INTO threads VALUES('\(second)','Other',1,'/projects/release');
            """)
        precondition(resolve()?.id == task && resolve()?.total == nil)
        precondition(resolve("malformed") == nil)
        precondition(resolve(UUID().uuidString) == nil)
        database(history, "CREATE TABLE thread_items(thread_id TEXT, item_type TEXT, item_json TEXT, rollout_ordinal INT);")
        func record(_ id: String, _ command: String, _ headers: String) throws {
            let item = ["command": command, "status": "completed", "aggregatedOutput": headers, "cwd": "/projects/release"]
            let json = String(decoding: try JSONSerialization.data(withJSONObject: item), as: UTF8.self)
                .replacingOccurrences(of: "'", with: "''")
            database(history, "INSERT INTO thread_items VALUES ('\(id)','commandExecution','\(json)',1)")
        }
        try record(second, "curl -I " + url.absoluteString, "HTTP/2 200\nContent-Length: 4000")
        try record(task, "curl -I https://cdn.example.org.invalid/releases/File.zip", "HTTP/2 200\nContent-Length: 1")
        try record(task, "curl -I https://cdn.example.org/releases/OldFile.zip", "HTTP/2 200\nContent-Length: 3")
        precondition(resolve()?.total == nil)
        try record(task, "/bin/zsh -lc \"curl -sSI " + url.absoluteString + " | grep content-length\"",
                   "HTTP/1.1 200 Connection established\r\n\r\nHTTP/2 200\nContent-Length: 16123456789\nplain text\nContent-Length: 99")
        precondition(resolve()?.total == 16_123_456_789)
        precondition(resolve(task, url)?.total == 16_123_456_789)
        try record(task, "curl --head https://cdn.example.org/another/File.zip", "HTTP/2 200\nContent-Length: 42")
        precondition(resolve()?.total == nil && resolve(task, url)?.total == 16_123_456_789)
        database(state, "UPDATE threads SET archived=0 WHERE id='\(second)'")
        precondition(resolve() == nil)
        precondition(resolve(task)?.title == "Download test")
        try record(second, "curl --output wrong " + url.absoluteString, "")
        precondition(resolve(nil, url) == nil)
        try record(task, "/bin/zsh -lc '/usr/bin/curl -q -o ./download " + url.absoluteString + "'", "")
        precondition(resolve(nil, url)?.id == task)
        try record(second, "curl --output=/projects/release/download " + url.absoluteString, "")
        precondition(resolve(nil, url) == nil)
        precondition(CodexLookup.length("HTTP/2 302\nContent-Length: 7") == nil)
        precondition(CodexLookup.length("HTTP/2 206\nContent-Length: 7") == nil)
        precondition(CodexLookup.length("HTTP/2 206\nContent-Length: 7\nContent-Range: bytes 13-19/100") == 100)
        precondition(CodexLookup.length("HTTP/2 200\nContent-Length: 10\nContent-Length: 11") == nil)
        precondition(CodexLookup.length("HTTP/2 200\nContent-Encoding: gzip\nContent-Length: 20") == nil)
        precondition(CodexLookup.length("HTTP/2 403\nContent-Length: 7") == nil)
        precondition(!CodexLookup.matchesHead("curl -I https://cdn.example.org/File.zip?token=x", host: "cdn.example.org", name: "File.zip"))
        precondition(!CodexLookup.matchesHead("curl -I https://cdn.example.org/File.zip https://cdn.example.org/File2.zip", host: "cdn.example.org", name: "File.zip"))
        print("PASS read-only task lookup, shared directories, exact URL match and response sizes")
    }
}
