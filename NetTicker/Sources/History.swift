import Foundation
import SQLite3

struct DayStats {
    var rx: Int64 = 0
    var tx: Int64 = 0
    var rxPeak: Double = 0
    var txPeak: Double = 0
    var duration: Double = 0

    fileprivate mutating func add(_ entry: DayStats) {
        rx += entry.rx
        tx += entry.tx
        rxPeak = max(rxPeak, entry.rxPeak)
        txPeak = max(txPeak, entry.txPeak)
        duration += entry.duration
    }
}

/// A single serial queue owns this connection. All timestamps are Unix seconds.
/// Callers choose local midnight using Calendar for correct 23/24/25-hour days.
final class History {
    private var db: OpaquePointer?
    private var insert: OpaquePointer?
    private static let retention: Int64 = 8 * 86_400

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(url.path, &db, flags, nil) == SQLITE_OK else { throw error() }
        sqlite3_busy_timeout(db, 2000)
        try execute("""
            PRAGMA journal_mode = WAL;
            PRAGMA synchronous = NORMAL;
            CREATE TABLE IF NOT EXISTS samples (
                t INTEGER PRIMARY KEY, rx INTEGER NOT NULL, tx INTEGER NOT NULL, seconds REAL NOT NULL
            );
            CREATE TABLE IF NOT EXISTS minutes (
                t INTEGER PRIMARY KEY, rx INTEGER NOT NULL, tx INTEGER NOT NULL,
                rpeak REAL NOT NULL, tpeak REAL NOT NULL, seconds REAL NOT NULL
            );
            """)
        // Rebuild at most 60 samples in the same transaction, even when a second
        // is overwritten. A replaced maximum must not survive in the minute.
        let refresh = """
            INSERT INTO minutes
            SELECT NEW.t / 60 * 60, SUM(rx), SUM(tx), MAX(rx/seconds), MAX(tx/seconds), SUM(seconds)
            FROM samples WHERE t >= NEW.t / 60 * 60 AND t < NEW.t / 60 * 60 + 60
            ON CONFLICT(t) DO UPDATE SET rx=excluded.rx, tx=excluded.tx, rpeak=excluded.rpeak,
                tpeak=excluded.tpeak, seconds=excluded.seconds;
            """
        try execute("""
            CREATE TRIGGER IF NOT EXISTS rollup_insert AFTER INSERT ON samples BEGIN
                \(refresh)
                DELETE FROM samples WHERE t <= NEW.t - \(Self.retention);
                DELETE FROM minutes WHERE t <= NEW.t - \(Self.retention);
            END;
            CREATE TRIGGER IF NOT EXISTS rollup_update AFTER UPDATE ON samples BEGIN
                \(refresh)
            END;
            """)
        insert = try prepare("""
            INSERT INTO samples(t,rx,tx,seconds) VALUES(?,?,?,?)
            ON CONFLICT(t) DO UPDATE SET rx=excluded.rx, tx=excluded.tx, seconds=excluded.seconds
            """)
    }

    deinit {
        sqlite3_finalize(insert)
        sqlite3_close_v2(db)
    }

    private func error() -> Failure {
        guard let db = db else { return Failure("无法打开流量数据库") }
        return Failure("流量记录读写失败（\(String(cString: sqlite3_errmsg(db)))）")
    }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw error() }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
              let stmt = stmt else { throw error() }
        return stmt
    }

    /// Submit only valid measurements. There is no zero-filling during sleep or downtime.
    func append(time: Int64, rx: Int64, tx: Int64, duration: Double) throws {
        guard time >= 0, rx >= 0, tx >= 0, duration > 0, duration.isFinite else {
            throw Failure("无效的网速采样")
        }
        defer { sqlite3_reset(insert) }
        sqlite3_bind_int64(insert, 1, time)
        sqlite3_bind_int64(insert, 2, rx)
        sqlite3_bind_int64(insert, 3, tx)
        sqlite3_bind_double(insert, 4, duration)
        guard sqlite3_step(insert) == SQLITE_DONE else { throw error() }
    }

    /// Both tables expose the same measurements in ascending time order.
    /// The oldest partly expired minute is always read directly from samples.
    private func scan(_ since: Int64, _ until: Int64, minutes: Bool,
                      _ visit: (Int64, DayStats) -> Void) throws {
        guard since < until else { return }
        let source = minutes ? "t,rx,tx,rpeak,tpeak,seconds FROM minutes"
                             : "t,rx,tx,rx/seconds,tx/seconds,seconds FROM samples"
        let stmt = try prepare("SELECT \(source) WHERE t >= ? AND t < ? ORDER BY t")
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, since)
        sqlite3_bind_int64(stmt, 2, until)
        var code = sqlite3_step(stmt)
        while code == SQLITE_ROW {
            visit(sqlite3_column_int64(stmt, 0),
                  DayStats(rx: sqlite3_column_int64(stmt, 1),
                           tx: sqlite3_column_int64(stmt, 2),
                           rxPeak: sqlite3_column_double(stmt, 3),
                           txPeak: sqlite3_column_double(stmt, 4),
                           duration: sqlite3_column_double(stmt, 5)))
            code = sqlite3_step(stmt)
        }
        guard code == SQLITE_DONE else { throw error() }
    }

    private func read(_ since: Int64, _ until: Int64, aligned: Bool,
                      _ visit: (Int64, DayStats) -> Void) throws {
        guard since < until else { return }
        if aligned {
            let stmt = try prepare("SELECT MIN(t) FROM samples")
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_step(stmt) == SQLITE_ROW else { throw error() }
            let first = max(since, sqlite3_column_int64(stmt, 0))
            guard first < until else { return }
            let start = (first + 59) / 60 * 60
            let end = until / 60 * 60
            if start < end {
                try scan(first, start, minutes: false, visit)
                try scan(start, end, minutes: true, visit)
                try scan(end, until, minutes: false, visit)
                return
            }
        }
        try scan(since, until, minutes: false, visit)
    }

    /// All query ranges are half open, [since, until).
    func stats(since: Int64, until: Int64) throws -> DayStats {
        var total = DayStats()
        try read(since, until, aligned: true) { _, value in total.add(value) }
        return total
    }

    /// Return [bucket start, average download, average upload, peak download,
    /// peak upload, elapsed sample seconds]. Rates are bytes/s. Gaps yield no row.
    func buckets(since: Int64, until: Int64, step: Int64) throws -> [[Double]] {
        guard step > 0 else { throw Failure("统计间隔必须大于零") }
        var rows = [[Double]]()
        var start = since
        var sum = DayStats()
        func flush() {
            guard sum.duration > 0 else { return }
            rows.append([Double(start), Double(sum.rx) / sum.duration, Double(sum.tx) / sum.duration,
                         sum.rxPeak, sum.txPeak, sum.duration])
        }
        let aligned = since % 60 == 0 && step % 60 == 0
        try read(since, until, aligned: aligned) { time, value in
            let bucket = since + (time - since) / step * step
            if bucket != start {
                flush()
                sum = DayStats()
                start = bucket
            }
            sum.add(value)
        }
        flush()
        return rows
    }
}
