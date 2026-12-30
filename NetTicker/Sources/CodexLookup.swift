import Foundation
import SQLite3

struct CodexMatch {
    let id: String
    let title: String
    let total: Int64?
}

/// Local, on-demand lookup. Never send a request or open the Codex databases
/// for writing. The app surfaces only the task title and a verified byte count.
final class CodexLookup {
    private let root: URL
    init(root: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")) {
        self.root = root
    }

    private func database(_ prefix: String) -> URL? {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        let versions: [(Int, String)] = files.compactMap { name in
            guard name.hasPrefix(prefix), name.hasSuffix(".sqlite"),
                  let version = Int(name.dropFirst(prefix.count).dropLast(7)) else { return nil }
            return (version, name)
        }
        return versions.max { $0.0 < $1.0 }.map { root.appendingPathComponent($0.1) }
    }

    private func query(_ prefix: String, _ sql: String, _ parameters: [String],
                       _ read: (String, String) -> Void) {
        guard let path = database(prefix)?.path else { return }
        var connection: OpaquePointer?
        defer { if let db = connection { sqlite3_close(db) } }
        guard sqlite3_open_v2(path, &connection, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let db = connection, sqlite3_db_readonly(db, "main") == 1 else { return }
        sqlite3_busy_timeout(db, 75)
        var handle: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &handle, nil) == SQLITE_OK, let statement = handle else { return }
        defer { sqlite3_finalize(statement) }
        for (i, argument) in parameters.enumerated() {
            let code = sqlite3_bind_text(statement, Int32(i + 1), argument, -1,
                                         unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            guard code == SQLITE_OK else { return }
        }
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let a = sqlite3_column_text(statement, 0), let b = sqlite3_column_text(statement, 1) else { continue }
            read(String(cString: a), String(cString: b))
        }
    }

    // Compare recorded paths without probing either directory or following
    // symlinks. In particular, never standardize an untrusted "../" on disk.
    private static func lexicalPath(_ value: String) -> String {
        guard value.hasPrefix("/") else { return "" }
        var parts: [Substring] = []
        for part in value.split(separator: "/") {
            if part == "." { continue }
            if part == ".." {
                guard !parts.isEmpty else { return "" }
                parts.removeLast()
            } else { parts.append(part) }
        }
        return "/" + parts.joined(separator: "/")
    }

    func lookup(threadID: String?, cwd: String, output: String?, remoteName: String?, host: String?,
                safeURL: URL? = nil) -> CodexMatch? {
        let knownID = threadID.flatMap { UUID(uuidString: $0)?.uuidString.lowercased() }
        guard threadID == nil || knownID != nil else { return nil }
        let directory = Self.lexicalPath(cwd)
        guard knownID != nil || (directory.hasPrefix("/") && directory != "/") else { return nil }
        let selector = knownID != nil ? "id = ?" : "cwd = ? AND archived = 0"
        // On current versions 'name' is the sidebar label. 'title' can contain
        // the entire first prompt, so never fall back to that private text.
        var hits = [(id: String, title: String)]()
        query("state_", "SELECT id, coalesce(name,'') FROM threads WHERE " + selector + " LIMIT 17",
              [knownID ?? directory]) { id, raw in
            let label = raw.components(separatedBy: .controlCharacters).joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            hits.append((id, String(label.prefix(200))))
        }
        // Shared project directories are not proof that a particular chat
        // launched a process. Never guess by selecting the most recent task.
        if hits.count > 1 {
            guard knownID == nil, let match = uniqueDownload(in: hits.map { $0.id }, cwd: directory,
                output: output, remoteName: remoteName, host: host, safeURL: safeURL) else { return nil }
            hits.removeAll { $0.id != match }
        }
        guard hits.count == 1, let task = hits.first, !task.title.isEmpty else { return nil }
        var total: Int64?
        if let host = host?.lowercased(), !host.isEmpty,
           let file = remoteName, !file.isEmpty, file != "/", !file.contains("/") {
            let sql = """
                SELECT json_extract(item_json,'$.command'),
                       substr(json_extract(item_json,'$.aggregatedOutput'),1,16384)
                  FROM thread_items
                 WHERE thread_id = ? AND item_type = 'commandExecution'
                   AND instr(item_json, ?) > 0 AND json_valid(item_json)
                   AND json_extract(item_json,'$.status') = 'completed'
                   AND instr(lower(json_extract(item_json,'$.command')), ?) > 0
                   AND (instr(lower(item_json), 'content-length:') > 0 OR
                        instr(lower(item_json), 'content-range:') > 0)
                 ORDER BY rollout_ordinal DESC LIMIT 16
                """
            var sizes = Set<Int64>()
            query("thread_history_", sql, [task.id, file, host]) { command, response in
                guard Self.matchesHead(command, host: host, name: file, safeURL: safeURL),
                      let length = Self.length(response) else { return }
                sizes.insert(length)
            }
            if sizes.count == 1 { total = sizes.first }
        }
        return CodexMatch(id: task.id, title: task.title, total: total)
    }

    /// If multiple chats share a workspace, accept only one whose own curl
    /// command matches this URL and output. No message text or other workspaces
    /// are searched. A shell pipeline or ambiguous batch deliberately yields nil.
    private func uniqueDownload(in candidates: [String], cwd: String, output: String?, remoteName: String?,
                                host: String?, safeURL: URL?) -> String? {
        guard let output, !output.isEmpty, let host = host?.lowercased(), !host.isEmpty,
              let file = remoteName, !file.isEmpty, let url = safeURL, file == url.lastPathComponent,
              url.host?.lowercased() == host, url.user == nil, url.password == nil, url.query == nil,
              url.fragment == nil, candidates.count <= 16 else { return nil }
        let placeholders = Array(repeating: "?", count: candidates.count).joined(separator: ",")
        let sql = """
            SELECT thread_id, json_extract(item_json, '$.command')
              FROM thread_items
             WHERE thread_id IN (\(placeholders)) AND item_type='commandExecution'
               AND instr(item_json, ?) > 0 AND instr(item_json, 'curl') > 0 AND json_valid(item_json)
               AND json_extract(item_json, '$.cwd') = ?
               AND instr(json_extract(item_json, '$.command'), ?) > 0
             LIMIT 65
            """
        let absolute: (String) -> String = { path in
            let resolved = path.hasPrefix("/") ? path : (cwd as NSString).appendingPathComponent(path)
            return Self.lexicalPath(resolved)
        }
        let target = absolute(output)
        guard !target.isEmpty else { return nil }
        var matches = Set<String>(), count = 0
        query("thread_history_", sql, candidates + [file, cwd, url.absoluteString]) { id, raw in
            count += 1
            guard let prefix = raw.split(whereSeparator: { ";|\n&".contains($0) }).first else { return }
            let command = String(prefix).replacingOccurrences(of: "\\\"", with: "\"")
            guard command.range(of: #"(?:^|[\s"'/])curl\s"#, options: .regularExpression) != nil,
                  !command.contains("--output-dir"), !command.contains("--next") else { return }
            let words = command.split(whereSeparator: { $0.isWhitespace || "\"'".contains($0) })
            let urls = words.filter { $0.hasPrefix("https://") || $0.hasPrefix("http://") }
            guard urls.count == 1, urls.first == Substring(url.absoluteString) else { return }
            var outputs = [String]()
            for (i, arg) in words.enumerated() {
                if (arg == "-o" || arg == "--output") && i + 1 < words.count {
                    outputs.append(String(words[i + 1]))
                } else if arg.hasPrefix("--output=") {
                    outputs.append(String(arg.dropFirst(9)))
                } else if arg.hasPrefix("-o") && arg.count > 2 {
                    outputs.append(String(arg.dropFirst(2)))
                } else if arg == "-O" || arg == "--remote-name" {
                    outputs.append(file)
                }
            }
            if outputs.count == 1 && absolute(outputs[0]) == target { matches.insert(id) }
        }
        return count <= 64 && matches.count == 1 ? matches.first : nil
    }

    /// Only an unambiguous single URL is accepted. Ignore command text following
    /// the curl pipeline, e.g. a grep filter or a separate diagnostic command.
    static func matchesHead(_ raw: String, host: String, name: String, safeURL: URL? = nil) -> Bool {
        guard let prefix = raw.split(whereSeparator: { ";|\n&".contains($0) }).first else { return false }
        let command = String(prefix)
        guard command.range(of: #"(?:^|[\s"'/])curl\s"#, options: .regularExpression) != nil,
              command.range(of: #"(?:^|\s)(?:--head|-[a-zA-Z]*I[a-zA-Z]*)(?:\s|$)"#, options: .regularExpression) != nil else { return false }
        let urls = command.split(whereSeparator: { $0.isWhitespace || "\"'\\".contains($0) })
            .filter { $0.hasPrefix("https://") || $0.hasPrefix("http://") }
        guard urls.count == 1, let rawURL = urls.first, let url = URL(string: String(rawURL)),
              url.host?.lowercased() == host.lowercased(), url.lastPathComponent == name,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return false }
        if let safeURL {
            return url.scheme?.lowercased() == safeURL.scheme?.lowercased() &&
                url.port == safeURL.port && url.path == safeURL.path &&
                url.host?.lowercased() == safeURL.host?.lowercased()
        }
        return true
    }

    /// Parse only the HTTP header block at the start of the response. Never
    /// interpret the Content-Length of a partial reply as the full file size.
    static func length(_ raw: String) -> Int64? {
        var code: Int?, sizes = Set<Int64>(), totals = Set<Int64>()
        var seen = false
        for piece in raw.prefix(16384).split(whereSeparator: { $0.isNewline }) {
            let line = piece.trimmingCharacters(in: .whitespaces).lowercased()
            if line.hasPrefix("http/") {
                guard let status = line.split(separator: " ").dropFirst().first.flatMap({ Int($0) }) else { return nil }
                code = status
                seen = true
                sizes.removeAll()
                totals.removeAll()
            } else if line.hasPrefix("content-length:") {
                let value = line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)
                guard let count = Int64(value), count > 0 else { return nil }
                seen = true
                sizes.insert(count)
            } else if line.hasPrefix("content-range:") {
                guard let slash = line.lastIndex(of: "/"), line.contains("bytes "),
                      let count = Int64(line[line.index(after: slash)...]), count > 0 else { return nil }
                seen = true
                totals.insert(count)
            } else if seen && (!line.contains(":") || line.hasPrefix("//")) {
                break
            } else if line.hasPrefix("content-encoding:") && !line.hasSuffix("identity") {
                return nil
            }
        }
        guard seen, code == nil || code == 200 || code == 206 else { return nil }
        if !totals.isEmpty { return totals.count == 1 ? totals.first : nil }
        return code != 206 && sizes.count == 1 ? sizes.first : nil
    }
}
