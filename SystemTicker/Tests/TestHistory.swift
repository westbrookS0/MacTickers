import Foundation
import SQLite3

@main
enum TestHistory {
    private static let start: Int64 = 1_735_660_800 // 2025-01-01 00:00:00 at UTC+8
    private static let day: Int64 = 86_400
    private static let width = Reading.columns.count + 1
    private static let zone = TimeZone(secondsFromGMT: 8 * 3600)!

    private static func row(_ time: Int64, cpu: Double? = 23.25) -> Reading {
        Reading(time, [cpu, 11_123_456_789, 0, 1456, 32.625, 20, 3.25, 1.125,
                       17_179_869_184, 321_000_000, 2_147_483_648, nil, 0,
                       0, 1456, 85, 1, 0, 1, 21.375, 0, -21.375, 45.875, 11.75, 23, 2_345_678_901, 63.875])
    }

    // Decode exactly how the WebKit client does: one Float32 time offset
    // followed by 27 Float32 readings. Missing measurements must remain NaN.
    private static func checkSnapshot(_ db: History, _ a: Int64, _ b: Int64, _ rows: [Reading]) throws {
        let string = try db.snapshot(a, b)
        guard let data = Data(base64Encoded: string) else { preconditionFailure("Invalid base64") }
        precondition(data.count == rows.count * width * MemoryLayout<Float>.size)
        if rows.isEmpty { precondition(string.isEmpty); return }
        var floats = [Float](repeating: 0, count: rows.count * width)
        _ = floats.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        for (i, row) in rows.enumerated() {
            precondition(floats[i * width] == Float(row.time - a), "Wrong offset at row \(i)")
            for (j, value) in row.values.enumerated() {
                let actual = floats[i * width + j + 1]
                if let value {
                    precondition(actual == Float(value), "Wrong value at row \(i) column \(j)")
                } else {
                    precondition(actual.isNaN, "Missing reading became a value at row \(i) column \(j)")
                }
            }
        }
    }

    private static func checkRows(_ db: History, _ a: Int64, _ b: Int64, _ expected: [Reading]) throws {
        let rows = try db.rows(a, b)
        precondition(rows.count == expected.count)
        for (got, wanted) in zip(rows, expected) {
            precondition(got.time == wanted.time && got.values == wanted.values)
        }
        try checkSnapshot(db, a, b, expected)
    }

    private static func checkRanking(_ db: History, _ t: Int64, _ expected: Data?) throws {
        let got = try db.gpuProcesses(at: t)
        precondition(got == expected, "Wrong process payload at \(t)")
    }

    private static func checkSystem(_ db: History, _ a: Int64, _ b: Int64, _ expected: [(Int64, Data)]) throws {
        let got = try db.systemProcesses(from: a, through: b)
        precondition(got.count == expected.count)
        for (actual, wanted) in zip(got, expected) {
            precondition(actual == wanted, "Wrong CPU/RAM frame at \(wanted.0)")
        }
    }

    private static func systemRankings(_ url: URL) throws {
        let t = start + 60
        let gpu = Data([3, 2, 1])
        let header = Data(repeating: 255, count: 16_384)
        let delta = Data([0, 128, 0, 44, 0])
        let empty = Data()
        do {
            let db = try History(url: url)
            let observer = try History(url: url)
            try checkSystem(db, t, t, [])
            try db.append(row(t + 3), systemProcesses: empty)
            try db.append(row(t - 1), systemProcesses: delta)
            try db.append(row(t + 1), gpuProcesses: gpu, systemProcesses: delta)
            try db.append(row(t), gpuProcesses: gpu, systemProcesses: header)
            try db.append(row(t + 2), gpuProcesses: gpu)
            try checkSystem(db, t, t + 1, [(t,header), (t + 1,delta)])
            try checkSystem(db, t + 3, t + 3, [(t + 3,empty)])
            try checkSystem(db, t + 1, t, [])
            try checkSystem(db, t + 2, t + 2, [])
            try checkSystem(observer, t - 1, t + 3, [])
            try db.flush()
            try checkSystem(observer, t - 1, t + 3, [(t - 1,delta), (t,header), (t + 1,delta), (t + 3,empty)])
            try checkRanking(observer, t, gpu)
            try checkRanking(observer, t + 1, gpu)
            let copy = try db.systemProcesses(from: t, through: t + 1)
            try db.append(row(t), gpuProcesses: gpu)
            try db.append(row(t + 1), systemProcesses: header)
            try checkSystem(db, t, t + 3, [(t + 1,header), (t + 3,empty)])
            try checkRanking(db, t + 1, nil)
            try checkSystem(observer, t, t + 1, [(t,header), (t + 1,delta)])
            precondition(copy[0].1 == header && copy[1].1 == delta)
        }
        let reopened = try History(url: url)
        try checkSystem(reopened, t - 1, t + 3, [(t - 1,delta), (t + 1,header), (t + 3,empty)])
        try checkRanking(reopened, t, gpu)
        try checkRanking(reopened, t + 1, nil)
        try checkRows(reopened, t, t + 4, [row(t), row(t + 1), row(t + 2), row(t + 3)])
    }

    private static func processRankings(_ url: URL) throws {
        let payload = Data([0, 255, 1, 0, 128])
        let long = Data(repeating: 42, count: 8_192)
        do {
            let db = try History(url: url)
            let observer = try History(url: url)
            try checkRanking(db, start, nil)
            try db.append(row(start), gpuProcesses: payload)
            try db.append(row(start + 1), gpuProcesses: Data())
            try db.append(row(start + 2))
            try checkRanking(db, start, payload)
            try checkRanking(db, start + 1, Data())
            try checkRanking(db, start + 2, nil)
            try checkRanking(observer, start, nil)
            try db.flush()
            try checkRanking(observer, start, payload)
            try checkRanking(observer, start + 1, Data())
            try db.append(row(start), gpuProcesses: long)
            let independentCopy = try db.gpuProcesses(at: start)
            try db.append(row(start))
            try checkRanking(db, start, nil)
            try checkRanking(observer, start, payload)
            precondition(independentCopy == long)
            try db.append(row(start + 2), gpuProcesses: long)
        }
        let reopened = try History(url: url)
        try checkRanking(reopened, start, nil)
        try checkRanking(reopened, start + 1, Data())
        try checkRanking(reopened, start + 2, long)
        try checkRows(reopened, start, start + day, [row(start), row(start + 1), row(start + 2)])
    }

    private static func roundTrip(_ url: URL) throws {
        precondition(Reading.headers.count == 27 && Reading.columns.count == 27 && width == 28)
        precondition(Reading.columns[19..<22] == ["system_watts", "input_watts", "battery_watts"])
        precondition(Reading.columns[22..<26] == ["gpu_pct", "gpu_renderer_pct", "gpu_tiler_pct", "gpu_in_use_bytes"])
        precondition(Reading.columns[26] == "cpu_c" && Reading.headers[26] == "CPU温度(°C)")
        precondition(Set(Reading.columns).count == Reading.columns.count)
        let before = row(start - 1)
        var values = row(start).values
        values[0] = .nan
        values[3] = 0
        values[4] = .infinity
        values[13] = -.infinity
        values[14] = nil
        values[19] = nil
        values[20] = 41.25
        values[21] = 18.875
        values[22] = 0
        values[23] = nil
        values[24] = .nan
        values[25] = 0
        values[26] = .nan
        let midnight = Reading(start, values)
        for j in [0, 4, 11, 13, 14, 19, 23, 24, 26] {
            precondition(midnight.values[j] == nil && midnight.json[j] is NSNull)
        }
        precondition(midnight.json[3] as? Double == 0)
        precondition(JSONSerialization.isValidJSONObject(midnight.json))
        let later = row(start + 8, cpu: 0)
        let next = row(start + day, cpu: 100)
        let all = [before, midnight, later, next]
        do {
            let db = try History(url: url)
            try checkRows(db, start, start + day, [])
            // Deliberate out-of-order writes, a gap, and a replacement with nils.
            for r in [later, before, row(start), next, midnight] { try db.append(r) }
            try checkRows(db, start - day, start, [before])
            try checkRows(db, start, start + day, [midnight, later])
            try checkRows(db, start + 1, start + 8, [])
            try checkRows(db, start, start, [])
            try checkRows(db, start + day, start + 2 * day, [next])
            try checkRows(db, start - 1, start + day + 1, all)
            // The uncommitted tail must be saved when the connection closes.
        }
        let db = try History(url: url)
        try checkRows(db, start - 1, start + day + 1, all)
        let rows = try db.rows(start - 1, start + 1)
        let csv = History.csv(rows, timeZone: zone)
        let lines = csv.components(separatedBy: "\r\n")
        precondition(lines.count == 4 && lines.last == "")
        precondition(lines[0] == "\u{feff}时间(含时区)," + Reading.headers.joined(separator: ","))
        precondition(lines[1] == "2024-12-31T23:59:59+08:00,23.2500,11123456789,0,1456,32.6250,20,3.2500,1.1250,17179869184,321000000,2147483648,,0,0,1456,85,1,0,1,21.3750,0,-21.3750,45.8750,11.7500,23,2345678901,63.8750")
        precondition(lines[2] == "2025-01-01T00:00:00+08:00,,11123456789,0,0,,20,3.2500,1.1250,17179869184,321000000,2147483648,,0,,,85,1,0,1,,41.2500,18.8750,0,,,0,")
        let emptyCSV = History.csv([], timeZone: zone)
        precondition(emptyCSV == lines[0] + "\r\n")
    }

    private static func independentTemperatures(_ url: URL) throws {
        // Older rows have battery only. A desktop can have CPU temperature
        // without a battery or any GPU data. Never carry either reading over.
        func point(_ offset: Int64, _ battery: Double?, _ cpu: Double?) -> Reading {
            var values = [Double?](repeating: nil, count: Reading.columns.count)
            values[4] = battery
            values[26] = cpu
            return Reading(start + offset, values)
        }
        let samples = [point(0, 29.75, nil), point(1, nil, 72.125), point(2, 34, 58), point(3, nil, nil)]
        let db = try History(url: url)
        for reading in samples { try db.append(reading) }
        try checkRows(db, start, start+4, samples)
        try db.append(point(2, 34, nil))
        try db.flush()
        let reader = try History(url: url)
        try checkRows(reader, start, start+4, [samples[0], samples[1], point(2, 34, nil), samples[3]])
    }

    private static func upgrade(_ url: URL, withPower: Bool, withGPU: Bool = false, withGPURank: Bool = false,
                                withSystemRank: Bool = false) throws {
        // A genuine v1 schema, independent of the new code's column definitions.
        var old: OpaquePointer?
        precondition(sqlite3_open(url.path, &old) == SQLITE_OK)
        defer { sqlite3_close_v2(old) }
        func run(_ sql: String) {
            precondition(sqlite3_exec(old, sql, nil, nil, nil) == SQLITE_OK,
                         String(cString: sqlite3_errmsg(old)))
        }
        func oldWrite(_ t: Int64) {
            run("""
                INSERT OR REPLACE INTO samples VALUES(
                  \(t),23.25,11123456789,0,1456,32.625,20,3.25,1.125,17179869184,321000000,
                  2147483648,NULL,0,0,1456,85,1,0,1);
                """)
            if withPower {
                run("INSERT OR REPLACE INTO power_samples VALUES(\(t),21.375,0,-21.375)")
            }
            if withGPU {
                run("INSERT OR REPLACE INTO gpu_samples VALUES(\(t),45.875,11.75,23,2345678901)")
            }
            if withGPURank {
                run("INSERT OR REPLACE INTO gpu_process_samples VALUES(\(t),X'000102')")
            }
            if withSystemRank {
                run("INSERT OR REPLACE INTO system_process_samples VALUES(\(t),X'600102')")
            }
        }
        func oldReading(_ t: Int64) -> Reading {
            let count = withGPU ? 26 : (withPower ? 22 : 19)
            return Reading(t, Array(row(t).values.prefix(count)) + Array(repeating: nil, count: Reading.columns.count - count))
        }
        run("""
            PRAGMA journal_mode=WAL;
            CREATE TABLE samples (
                t INTEGER PRIMARY KEY, cpu_pct REAL,ram_bytes REAL,swap_bytes REAL,fan_max_rpm REAL,
                battery_c REAL,user_pct REAL,system_pct REAL,load_1m REAL,ram_total_bytes REAL,
                compressed_bytes REAL,swap_total_bytes REAL,swap_in_Bps REAL,swap_out_Bps REAL,
                fan1_rpm REAL,fan2_rpm REAL,charge_pct REAL,power_source REAL,thermal_state REAL,
                memory_pressure REAL);
            """)
        if withPower {
            run("""
                CREATE TABLE power_samples (
                    t INTEGER PRIMARY KEY,system_watts REAL,input_watts REAL,battery_watts REAL);
                CREATE TRIGGER clear_power_on_insert AFTER INSERT ON samples BEGIN
                    DELETE FROM power_samples WHERE t=NEW.t;
                END;
                CREATE TRIGGER clear_power_on_delete AFTER DELETE ON samples BEGIN
                    DELETE FROM power_samples WHERE t=OLD.t;
                END;
                """)
        }
        if withGPU {
            run("""
                CREATE TABLE gpu_samples (
                    t INTEGER PRIMARY KEY,gpu_pct REAL,gpu_renderer_pct REAL,gpu_tiler_pct REAL,gpu_in_use_bytes REAL);
                CREATE TRIGGER clear_gpu_on_insert AFTER INSERT ON samples BEGIN
                    DELETE FROM gpu_samples WHERE t=NEW.t;
                END;
                CREATE TRIGGER clear_gpu_on_delete AFTER DELETE ON samples BEGIN
                    DELETE FROM gpu_samples WHERE t=OLD.t;
                END;
                """)
        }
        if withGPURank {
            run("""
                CREATE TABLE gpu_process_samples (t INTEGER PRIMARY KEY, payload BLOB NOT NULL);
                CREATE TRIGGER clear_gpu_processes_on_insert AFTER INSERT ON samples BEGIN
                    DELETE FROM gpu_process_samples WHERE t=NEW.t;
                END;
                CREATE TRIGGER clear_gpu_processes_on_delete AFTER DELETE ON samples BEGIN
                    DELETE FROM gpu_process_samples WHERE t=OLD.t;
                END;
                """)
        }
        if withSystemRank {
            run("""
                CREATE TABLE system_process_samples (t INTEGER PRIMARY KEY, payload BLOB NOT NULL);
                CREATE TRIGGER clear_system_processes_on_insert AFTER INSERT ON samples BEGIN
                    DELETE FROM system_process_samples WHERE t=NEW.t;
                END;
                CREATE TRIGGER clear_system_processes_on_delete AFTER DELETE ON samples BEGIN
                    DELETE FROM system_process_samples WHERE t=OLD.t;
                END;
                """)
        }
        oldWrite(start)
        let existing: [(Int64,Data)] = withSystemRank ? [(start,Data([0x60,1,2]))] : []
        let oldRank = withGPURank ? Data([0,1,2]) : nil
        let payload = Data([42, 0, 255])
        let system = Data([55, 44, 33])
        let first = oldReading(start)
        let second = row(start + 1)
        do {
            let db = try History(url: url)
            try checkRows(db, start, start + day, [first])
            try checkRanking(db, start, oldRank)
            try checkSystem(db, start, start + day, existing)
            let csv = History.csv(try db.rows(start, start + day), timeZone: zone)
            let suffix = withGPU ? ",45.8750,11.7500,23,2345678901,\r\n" : (withPower ? ",-21.3750,,,,,\r\n" : ",1,,,,,,,,\r\n")
            precondition(csv.hasSuffix(suffix))
            try db.append(second, gpuProcesses: payload, systemProcesses: system)
            try db.append(row(start + 2), gpuProcesses: payload, systemProcesses: system)
            try db.append(oldReading(start + 2))
            try db.flush()
        }
        let reopened = try History(url: url)
        try checkRows(reopened, start, start + day, [first, second, oldReading(start + 2)])
        try checkRanking(reopened, start + 1, payload)
        try checkRanking(reopened, start + 2, nil)
        try checkRanking(reopened, start, oldRank)
        try checkSystem(reopened, start, start + day, existing + [(start + 1,system)])
        // The old writer can still use its original positional INSERT. Replacement
        // must not associate the previous version's GPU values with the new reading.
        oldWrite(start + 1)
        try checkRows(reopened, start, start + day, [first, oldReading(start + 1), oldReading(start + 2)])
        try checkRanking(reopened, start + 1, oldRank)
        let replacement: [(Int64,Data)] = withSystemRank ? [(start + 1, Data([0x60,1,2]))] : []
        try checkSystem(reopened, start, start + day, existing + replacement)
        try reopened.append(row(start + 3), gpuProcesses: payload, systemProcesses: system)
        try reopened.flush()
        run("DELETE FROM samples WHERE t <= \(start + 3)")
        var statement: OpaquePointer?
        let total = "SELECT (SELECT count(*) FROM power_samples) + (SELECT count(*) FROM gpu_samples) + (SELECT count(*) FROM gpu_process_samples) + (SELECT count(*) FROM system_process_samples) + (SELECT count(*) FROM cpu_temperature_samples)"
        precondition(sqlite3_prepare_v2(old, total, -1, &statement, nil) == SQLITE_OK)
        defer { sqlite3_finalize(statement) }
        precondition(sqlite3_step(statement) == SQLITE_ROW && sqlite3_column_int(statement, 0) == 0)
    }

    private static func transactions(_ url: URL) throws {
        let db = try History(url: url)
        let observer = try History(url: url)
        let batch = (0..<10).map { row(start + Int64($0)) }
        for r in batch.dropLast() { try db.append(r) }
        try checkRows(db, start, start + day, Array(batch.dropLast()))
        try checkRows(observer, start, start + day, [])
        try db.append(batch.last!)
        try checkRows(observer, start, start + day, batch)
        let extra = row(start + 20)
        try db.append(extra)
        try db.flush()
        try db.flush()
        try checkRows(observer, start, start + day, batch + [extra])
    }

    // Fail after the base metrics and GPU ranking have been written. Nothing
    // from this batch should leak, and the statement must remain reusable.
    private static func rollbackRankings(_ url: URL) throws {
        let db = try History(url: url)
        let gpu = Data([0, 77])
        let processes = Data([1, 22])
        var other: OpaquePointer?
        precondition(sqlite3_open(url.path, &other) == SQLITE_OK)
        defer { sqlite3_close_v2(other) }
        let reject = """
            CREATE TRIGGER reject_test_frame BEFORE INSERT ON system_process_samples
            WHEN NEW.t = \(start + 1) BEGIN
                SELECT RAISE(ABORT, 'Test failure');
            END;
            """
        precondition(sqlite3_exec(other, reject, nil, nil, nil) == SQLITE_OK)
        try db.append(row(start), gpuProcesses: gpu, systemProcesses: processes)
        do {
            try db.append(row(start + 1), gpuProcesses: gpu, systemProcesses: processes)
            preconditionFailure("An aborted insert must throw")
        } catch {
            try checkRows(db, start, start + day, [])
            try checkRanking(db, start, nil)
            try checkRanking(db, start + 1, nil)
            try checkSystem(db, start, start + day, [])
        }
        try db.append(row(start + 2), gpuProcesses: gpu, systemProcesses: processes)
        try db.flush()
        let observer = try History(url: url)
        try checkRows(observer, start, start + day, [row(start + 2)])
        try checkRanking(observer, start + 2, gpu)
        try checkSystem(observer, start, start + day, [(start + 2,processes)])
    }

    private static func retention(_ url: URL) throws {
        let db = try History(url: url)
        let cutoff = start + 8 * day
        let oldest = row(start + 1)
        let atCutoff = row(cutoff)
        let payload = Data([0, 1])
        for r in [row(start - 1), row(start), oldest, atCutoff] {
            try db.append(r, gpuProcesses: payload, systemProcesses: payload)
        }
        try checkRows(db, start - 1, cutoff + 1, [oldest, atCutoff])
        try checkRanking(db, start, nil)
        try checkRanking(db, oldest.time, payload)
        try checkSystem(db, start - 1, cutoff, [(oldest.time,payload), (cutoff,payload)])
        // Pruning is batched. The next sweep must remove the last expired row.
        let after = row(cutoff + 900)
        try db.append(after)
        try checkRows(db, start - 1, after.time + 1, [atCutoff, after])
        try checkRanking(db, oldest.time, nil)
        try checkRanking(db, atCutoff.time, payload)
        try checkSystem(db, start - 1, after.time, [(cutoff,payload)])
    }

    private static func fullDay(_ url: URL) throws {
        func now() -> Double { ProcessInfo.processInfo.systemUptime }
        let db = try History(url: url)
        let begin = now()
        let payload = Data(repeating: 78, count: 150)
        let anchor = Data(repeating: 123, count: 8192)
        let delta = Data(repeating: 45, count: 320)
        for i in 0..<day {
            try db.append(row(start + i, cpu: i % 17 == 0 ? nil : Double(i % 101)),
                          gpuProcesses: payload, systemProcesses: i % 60 == 0 ? anchor : delta)
        }
        try db.flush()
        let written = now()
        let reader = try History(url: url)
        for i in stride(from: Int64(0), to: day, by: 173) {
            try checkRanking(reader, start + i, payload)
        }
        for offset in stride(from: Int64(0), to: day, by: 60) {
            let a = start + offset
            try checkSystem(reader, a, a + 59, (0..<60).map { (a + Int64($0), $0 == 0 ? anchor : delta) })
        }
        let rows = try reader.rows(start, start + day)
        let read = now()
        precondition(rows.count == Int(day))
        for (i, r) in rows.enumerated() {
            let wanted = row(start + Int64(i), cpu: i % 17 == 0 ? nil : Double(i % 101))
            precondition(r.time == wanted.time && r.values == wanted.values)
        }
        let checked = now()
        try checkSnapshot(reader, start, start + day, rows)
        let snapshot = now()
        let csv = History.csv(rows, timeZone: zone)
        let exported = now()
        precondition(csv.utf8.filter { $0 == 10 }.count == Int(day) + 1)
        precondition(csv.contains("\r\n2025-01-01T23:59:59+08:00,"))
        print(String(format: "86,400 samples • write %.3f s • read %.3f s • snapshot + verify %.3f s • CSV %.3f s",
                     written - begin, read - written, snapshot - checked, exported - snapshot))
    }

    static func main() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("SystemTicker-History-" + UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        try roundTrip(folder.appendingPathComponent("samples.sqlite"))
        try independentTemperatures(folder.appendingPathComponent("temperatures.sqlite"))
        try processRankings(folder.appendingPathComponent("gpu-processes.sqlite"))
        try systemRankings(folder.appendingPathComponent("system-processes.sqlite"))
        try upgrade(folder.appendingPathComponent("history-v1.0.sqlite3"), withPower: false)
        try upgrade(folder.appendingPathComponent("history-v1.1.sqlite3"), withPower: true)
        try upgrade(folder.appendingPathComponent("history-v1.2.sqlite3"), withPower: true, withGPU: true)
        try upgrade(folder.appendingPathComponent("history-v1.3.sqlite3"), withPower: true, withGPU: true, withGPURank: true)
        try upgrade(folder.appendingPathComponent("history-v1.9.sqlite3"), withPower: true, withGPU: true, withGPURank: true, withSystemRank: true)
        try transactions(folder.appendingPathComponent("transactions.sqlite"))
        try rollbackRankings(folder.appendingPathComponent("rollback.sqlite"))
        try retention(folder.appendingPathComponent("retention.sqlite"))
        if CommandLine.arguments.contains("--full-day") {
            try fullDay(folder.appendingPathComponent("full-day.sqlite"))
        }
        print("History tests passed")
    }
}
