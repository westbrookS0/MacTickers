import Foundation
import SQLite3

// Storage and the UI share this ordering. An absent measurement stays
// NULL in the database, NaN in binary snapshots and blank in exported CSVs.
struct Reading {
    static let baseColumns = [
        "cpu_pct","ram_bytes","swap_bytes","fan_max_rpm","battery_c",
        "user_pct","system_pct","load_1m","ram_total_bytes","compressed_bytes",
        "swap_total_bytes","swap_in_Bps","swap_out_Bps","fan1_rpm","fan2_rpm",
        "charge_pct","power_source","thermal_state","memory_pressure"
    ]
    static let powerColumns = ["system_watts", "input_watts", "battery_watts"]
    static let gpuColumns = ["gpu_pct", "gpu_renderer_pct", "gpu_tiler_pct", "gpu_in_use_bytes"]
    static let cpuTemperatureColumns = ["cpu_c"]
    static let columns = baseColumns + powerColumns + gpuColumns + cpuTemperatureColumns
    static let headers = [
        "CPU占用(%)","内存已用(B)","Swap已用(B)","最高风扇转速(RPM)","电池温度(°C)",
        "用户CPU(%)","系统CPU(%)","1分钟平均负载","物理内存(B)","压缩内存(B)",
        "已分配Swap(B)","换入(B/s)","换出(B/s)","风扇1(RPM)","风扇2(RPM)",
        "电量(%)","供电(0电池 1接电 2充电)","热状态(0正常 1温热 2较高 3严重)","内存压力(1正常 2警告 4危急)",
        "系统功率(W)","输入功率(W)","电池功率(W 正充负放)",
        "GPU占用(%)","GPU渲染器占用(%)","GPU分块器占用(%)","GPU使用中内存(B)",
        "CPU温度(°C)"
    ]
    let time: Int64
    let values: [Double?]
    init(_ time: Int64, _ values: [Double?]) {
        precondition(values.count == Self.columns.count)
        self.time = time
        self.values = values.map { $0?.isFinite == true ? $0 : nil }
    }
    var json: [Any] { values.map { value -> Any in if let value { return value }; return NSNull() } }
}

// One connection owned by the sampler's serial queue. Keep a short transaction
// open to avoid one disk sync per sample. Reads on this connection see it too.
final class History {
    private var db: OpaquePointer?
    private var insert: OpaquePointer?
    private var insertPower: OpaquePointer?
    private var insertGPU: OpaquePointer?
    private var insertCPUTemperature: OpaquePointer?
    private var insertGPUProcesses: OpaquePointer?
    private var selectGPUProcesses: OpaquePointer?
    private var insertSystemProcesses: OpaquePointer?
    private var selectSystemProcesses: OpaquePointer?
    private var staged = 0
    private var lastPrune: Int64?
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
    init(url: URL) throws {
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(url.path, &db, flags, nil) == SQLITE_OK else { throw error() }
        sqlite3_busy_timeout(db, 1500)
        let columns = Reading.baseColumns.map { $0 + " REAL" }.joined(separator: ",")
        let powerColumns = Reading.powerColumns.map { $0 + " REAL" }.joined(separator: ",")
        let gpuColumns = Reading.gpuColumns.map { $0 + " REAL" }.joined(separator: ",")
        // Preserve v1.0–1.9 tables for old SELECT * and positional INSERTs.
        // No backfill is needed. All writers invalidate stale auxiliary data
        // even on INSERT OR REPLACE, which may not fire SQLite's DELETE trigger.
        try run("""
            PRAGMA journal_mode=WAL;
            PRAGMA synchronous=NORMAL;
            CREATE TABLE IF NOT EXISTS samples(t INTEGER PRIMARY KEY, \(columns));
            CREATE TABLE IF NOT EXISTS power_samples(t INTEGER PRIMARY KEY, \(powerColumns));
            CREATE TABLE IF NOT EXISTS gpu_samples(t INTEGER PRIMARY KEY, \(gpuColumns));
            CREATE TABLE IF NOT EXISTS cpu_temperature_samples(t INTEGER PRIMARY KEY, cpu_c REAL NOT NULL);
            CREATE TABLE IF NOT EXISTS gpu_process_samples(t INTEGER PRIMARY KEY, payload BLOB NOT NULL);
            CREATE TABLE IF NOT EXISTS system_process_samples(t INTEGER PRIMARY KEY, payload BLOB NOT NULL);
            CREATE TRIGGER IF NOT EXISTS clear_power_on_insert AFTER INSERT ON samples BEGIN
                DELETE FROM power_samples WHERE t=NEW.t;
            END;
            CREATE TRIGGER IF NOT EXISTS clear_power_on_delete AFTER DELETE ON samples BEGIN
                DELETE FROM power_samples WHERE t=OLD.t;
            END;
            CREATE TRIGGER IF NOT EXISTS clear_gpu_on_insert AFTER INSERT ON samples BEGIN
                DELETE FROM gpu_samples WHERE t=NEW.t;
            END;
            CREATE TRIGGER IF NOT EXISTS clear_gpu_on_delete AFTER DELETE ON samples BEGIN
                DELETE FROM gpu_samples WHERE t=OLD.t;
            END;
            CREATE TRIGGER IF NOT EXISTS clear_cpu_temperature_on_insert AFTER INSERT ON samples BEGIN
                DELETE FROM cpu_temperature_samples WHERE t=NEW.t;
            END;
            CREATE TRIGGER IF NOT EXISTS clear_cpu_temperature_on_delete AFTER DELETE ON samples BEGIN
                DELETE FROM cpu_temperature_samples WHERE t=OLD.t;
            END;
            CREATE TRIGGER IF NOT EXISTS clear_gpu_processes_on_insert AFTER INSERT ON samples BEGIN
                DELETE FROM gpu_process_samples WHERE t=NEW.t;
            END;
            CREATE TRIGGER IF NOT EXISTS clear_gpu_processes_on_delete AFTER DELETE ON samples BEGIN
                DELETE FROM gpu_process_samples WHERE t=OLD.t;
            END;
            CREATE TRIGGER IF NOT EXISTS clear_system_processes_on_insert AFTER INSERT ON samples BEGIN
                DELETE FROM system_process_samples WHERE t=NEW.t;
            END;
            CREATE TRIGGER IF NOT EXISTS clear_system_processes_on_delete AFTER DELETE ON samples BEGIN
                DELETE FROM system_process_samples WHERE t=OLD.t;
            END;
            """)
        func insertSQL(_ table: String, _ names: [String]) -> String {
            let fields = Array(repeating:"?", count: names.count + 1).joined(separator:",")
            return "INSERT OR REPLACE INTO \(table)(t,\(names.joined(separator:","))) VALUES(\(fields))"
        }
        insert = try prepare(insertSQL("samples", Reading.baseColumns))
        insertPower = try prepare(insertSQL("power_samples", Reading.powerColumns))
        insertGPU = try prepare(insertSQL("gpu_samples", Reading.gpuColumns))
        insertCPUTemperature = try prepare(insertSQL("cpu_temperature_samples", Reading.cpuTemperatureColumns))
        insertGPUProcesses = try prepare(insertSQL("gpu_process_samples", ["payload"]))
        selectGPUProcesses = try prepare("SELECT payload FROM gpu_process_samples WHERE t=?")
        insertSystemProcesses = try prepare(insertSQL("system_process_samples", ["payload"]))
        selectSystemProcesses = try prepare("SELECT t,payload FROM system_process_samples WHERE t BETWEEN ? AND ? ORDER BY t")
    }
    deinit {
        try? flush()
        sqlite3_finalize(insert)
        sqlite3_finalize(insertPower)
        sqlite3_finalize(insertGPU)
        sqlite3_finalize(insertCPUTemperature)
        sqlite3_finalize(insertGPUProcesses)
        sqlite3_finalize(selectGPUProcesses)
        sqlite3_finalize(insertSystemProcesses)
        sqlite3_finalize(selectSystemProcesses)
        sqlite3_close_v2(db)
    }
    private func error() -> Failure {
        guard let db else { return Failure("无法打开记录库") }
        return Failure("记录读写失败（\(String(cString: sqlite3_errmsg(db)))）")
    }
    private func run(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw error() }
    }
    private func prepare(_ sql: String) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw error() }
        return stmt
    }
    func flush() throws {
        if sqlite3_get_autocommit(db) == 0 { try run("COMMIT") }
        staged = 0
    }
    private func write(_ statement: OpaquePointer?, at time: Int64, values: ArraySlice<Double?>) throws {
        defer { sqlite3_reset(statement) }
        sqlite3_bind_int64(statement, 1, time)
        for (i,v) in values.enumerated() {
            if let v { sqlite3_bind_double(statement, Int32(i+2), v) }
            else { sqlite3_bind_null(statement, Int32(i+2)) }
        }
        guard sqlite3_step(statement) == SQLITE_DONE else { throw error() }
    }
    private func writeProcesses(_ stmt: OpaquePointer?, _ payload: Data, at time: Int64) throws {
        try payload.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            // Release SQLite's reference to the borrowed bytes before leaving the closure.
            defer { sqlite3_reset(stmt); sqlite3_clear_bindings(stmt) }
            guard sqlite3_bind_int64(stmt, 1, time) == SQLITE_OK else { throw error() }
            let rc = bytes.isEmpty ? sqlite3_bind_zeroblob(stmt, 2, 0)
                : sqlite3_bind_blob64(stmt, 2, bytes.baseAddress, UInt64(bytes.count), nil)
            guard rc == SQLITE_OK, sqlite3_step(stmt) == SQLITE_DONE else { throw error() }
        }
    }
    private func readProcesses(_ stmt: OpaquePointer?, column: Int32) throws -> Data? {
        guard sqlite3_column_type(stmt, column) == SQLITE_BLOB else { return nil }
        let count = Int(sqlite3_column_bytes(stmt, column))
        if count == 0 { return Data() }
        guard let bytes = sqlite3_column_blob(stmt, column) else { throw error() }
        return Data(bytes: bytes, count: count)
    }
    // Fetch one ranking on demand. Never load a day's worth of process names
    // into the chart snapshot or include them in the numeric CSV export.
    func gpuProcesses(at t: Int64) throws -> Data? {
        let stmt = selectGPUProcesses
        defer { sqlite3_reset(stmt) }
        guard sqlite3_bind_int64(stmt, 1, t) == SQLITE_OK else { throw error() }
        switch sqlite3_step(stmt) {
        case SQLITE_DONE: return nil
        case SQLITE_ROW: return try readProcesses(stmt, column: 0)
        default: throw error()
        }
    }
    // CPU and RAM share a stream of frames. A replay needs the minute's
    // baseline and all subsequent deltas through the chosen second, inclusive.
    func systemProcesses(from start: Int64, through end: Int64) throws -> [(Int64, Data)] {
        guard start <= end else { return [] }
        let stmt = selectSystemProcesses
        defer { sqlite3_reset(stmt) }
        guard sqlite3_bind_int64(stmt, 1, start) == SQLITE_OK,
              sqlite3_bind_int64(stmt, 2, end) == SQLITE_OK else { throw error() }
        var frames = [(Int64, Data)]()
        var rc = sqlite3_step(stmt)
        while rc == SQLITE_ROW {
            if let payload = try readProcesses(stmt, column: 1) {
                frames.append((sqlite3_column_int64(stmt, 0), payload))
            }
            rc = sqlite3_step(stmt)
        }
        guard rc == SQLITE_DONE else { throw error() }
        return frames
    }
    func append(_ row: Reading, gpuProcesses: Data? = nil, systemProcesses: Data? = nil) throws {
        do {
            if sqlite3_get_autocommit(db) != 0 { try run("BEGIN") }
            if lastPrune == nil || abs(row.time - lastPrune!) >= 900 {
                try run("DELETE FROM samples WHERE t <= \(row.time - 8 * 86400)")
                lastPrune = row.time
            }
            try write(insert, at: row.time, values: row.values.prefix(Reading.baseColumns.count))
            let extra = row.values.dropFirst(Reading.baseColumns.count)
            let power = extra.prefix(Reading.powerColumns.count)
            if power.contains(where: { $0 != nil }) {
                try write(insertPower, at: row.time, values: power)
            }
            let gpu = extra.dropFirst(Reading.powerColumns.count).prefix(Reading.gpuColumns.count)
            if gpu.contains(where: { $0 != nil }) {
                try write(insertGPU, at: row.time, values: gpu)
            }
            let temperature = row.values.suffix(Reading.cpuTemperatureColumns.count)
            if temperature.contains(where: { $0 != nil }) {
                try write(insertCPUTemperature, at: row.time, values: temperature)
            }
            if let gpuProcesses { try writeProcesses(insertGPUProcesses, gpuProcesses, at: row.time) }
            if let systemProcesses { try writeProcesses(insertSystemProcesses, systemProcesses, at: row.time) }
            staged += 1
            if staged >= 10 { try flush() }
        } catch {
            try? run("ROLLBACK")
            staged = 0
            lastPrune = nil
            throw error
        }
    }
    private func scan(_ start: Int64, _ end: Int64, visit: (Int64, OpaquePointer) -> Void) throws {
        let fields = Reading.baseColumns.map { "s." + $0 } + Reading.powerColumns.map { "p." + $0 }
            + Reading.gpuColumns.map { "g." + $0 } + Reading.cpuTemperatureColumns.map { "c." + $0 }
        let stmt = try prepare("""
            SELECT s.t,\(fields.joined(separator:",")) FROM samples AS s
            LEFT JOIN power_samples AS p ON p.t = s.t
            LEFT JOIN gpu_samples AS g ON g.t = s.t
            LEFT JOIN cpu_temperature_samples AS c ON c.t = s.t
            WHERE s.t >= ? AND s.t < ? ORDER BY s.t
            """)
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, start)
        sqlite3_bind_int64(stmt, 2, end)
        var rc = sqlite3_step(stmt)
        while rc == SQLITE_ROW {
            visit(sqlite3_column_int64(stmt, 0), stmt)
            rc = sqlite3_step(stmt)
        }
        guard rc == SQLITE_DONE else { throw error() }
    }
    // A 32-bit float holds every second-of-day exactly, even over DST changes.
    func snapshot(_ start: Int64, _ end: Int64) throws -> String {
        var data = [Float]()
        try scan(start,end) { t,stmt in
            data.append(Float(t-start))
            for col in 1...Int32(Reading.columns.count) {
                data.append(sqlite3_column_type(stmt,col) == SQLITE_NULL ? .nan : Float(sqlite3_column_double(stmt,col)))
            }
        }
        return data.withUnsafeBytes { Data($0).base64EncodedString() }
    }
    func rows(_ start: Int64, _ end: Int64) throws -> [Reading] {
        var rows = [Reading]()
        try scan(start,end) { t,stmt in
            let values: [Double?] = (1...Int32(Reading.columns.count)).map {
                sqlite3_column_type(stmt,$0) == SQLITE_NULL ? nil : sqlite3_column_double(stmt,$0)
            }
            rows.append(Reading(t,values))
        }
        return rows
    }
    static func csv(_ rows: [Reading], timeZone: TimeZone) -> String {
        let format = ISO8601DateFormatter()
        format.timeZone = timeZone
        var csv = "\u{feff}时间(含时区)," + Reading.headers.joined(separator:",") + "\r\n"
        for row in rows {
            csv += format.string(from: Date(timeIntervalSince1970: Double(row.time)))
            for v in row.values {
                csv += ","
                if let v { csv += v.rounded() == v ? String(format:"%.0f",v) : String(format:"%.4f",v) }
            }
            csv += "\r\n"
        }
        return csv
    }
}
