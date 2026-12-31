import Foundation
import SQLite3

package struct SourceStats {
    package let first: Int, last: Int, count: Int, eligible: Int
    package let median: Double?
}

package struct HistoryWindow: Equatable {
    package let end: Int, span: Int
    package let ac: Bool?
    private let revision: Int
    package init(end: Int, span: Int, ac: Bool? = nil, revision: Int = 0) {
        self.revision = revision
        self.end = end
        self.span = span
        self.ac = ac
    }
    package var bucket: Int {
        switch span {
        case 0...60: return 1
        case 61...1440: return 15
        case 1441...10080: return 60
        default: return 240
        }
    }
    package var resolution: String {
        switch bucket {
        case 1: return "1 min detail"
        case 15: return "15 min averages"
        case 60: return "Hourly averages"
        default: return "4 h averages"
        }
    }
}

package struct Sample: Equatable {
    package let count: Int
    package let powerCount: Int
    package let cpuCount: Int
    package let overhead: AppUsage?
    package let minute: Int
    package let bucketStart: Int, plotMinute: Int, plotWidth: Int
    package let ac: Bool
    package let watts: Double?
    package private(set) var average5: Double?
    package private(set) var median7: Double?
    package private(set) var budget: Double?
    package private(set) var sourceCount: Int?
    package let cpu: Double?
    package let swap: Int?
    package let pressure: Int
    package let charge: Int?
    package let tests: Int?
    package let servers: Int?
    package let families: String
    package let excluded: Bool
    package let alert: String
    package let interval: Int

    package init(_ r: Reading, minute: Int, excluded: Bool = false, alert: Bool = false, interval: Int = 1) {
        count = 1
        cpuCount = r.cpu == nil ? 0 : 1
        powerCount = r.watts == nil ? 0 : 1
        overhead = r.overhead
        self.minute = minute
        bucketStart = minute
        plotMinute = minute
        plotWidth = interval
        ac = r.external
        watts = r.watts
        cpu = r.cpu
        swap = r.swapMiB
        pressure = Int(r.pressure)
        charge = r.level
        tests = r.sampled ? r.tests : nil
        servers = r.sampled ? r.databases : nil
        families = r.workloads.sorted().joined(separator: ", ")
        self.excluded = excluded
        self.alert = alert ? r.reason ?? "" : ""
        self.interval = interval
    }

    fileprivate init(_ s: OpaquePointer, display: Bool) {
        func number(_ i: Int32) -> Double? {
            i >= sqlite3_column_count(s) || sqlite3_column_type(s, i) == SQLITE_NULL ? nil : sqlite3_column_double(s, i)
        }
        if display {
            average5 = number(22)
            median7 = number(23)
            budget = number(24)
            sourceCount = number(25).map(Int.init)
        }
        count = display ? 1 : number(22).map(Int.init) ?? 1
        powerCount = (display ? nil : number(23).map(Int.init)) ?? (number(2) == nil ? 0 : 1)
        cpuCount = (display ? nil : number(24).map(Int.init)) ?? (number(3) == nil ? 0 : 1)
        minute = Int(sqlite3_column_int64(s, 0))
        bucketStart = display ? minute : number(25).map(Int.init) ?? minute
        ac = sqlite3_column_int(s, 1) != 0
        watts = number(2)
        cpu = number(3)
        swap = number(4).map(Int.init)
        pressure = Int(sqlite3_column_int(s, 5))
        charge = number(6).map(Int.init)
        tests = number(7).map(Int.init)
        servers = number(8).map(Int.init)
        families = String(cString: sqlite3_column_text(s, 9))
        excluded = sqlite3_column_int(s, 10) != 0
        alert = String(cString: sqlite3_column_text(s, 11))
        interval = Int(sqlite3_column_int(s, 12))
        let sources = number(26).map(Int.init) ?? 1
        let position = number(27).map(Int.init) ?? 1
        plotWidth = interval / sources
        plotMinute = interval > 5 ? bucketStart + (2 * position - 1) * interval / (2 * sources) : minute
        overhead = number(13).map {
            AppUsage(memory: Int($0), disk: number(14).map(Int.init), seconds: number(15),
                     cpu: number(16), helpers: number(17), read: number(18).map(Int.init),
                     written: number(19).map(Int.init), milliwatts: number(20), batteryMWh: number(21))
        }
    }

    package var date: Date { Date(timeIntervalSince1970: Double(minute * 60)) }
}

package extension Array where Element == Sample {
    func mean(cpu: Bool) -> Double? {
        var total = 0.0, n = 0
        for row in self {
            let count = cpu ? row.cpuCount : row.powerCount
            n += count
            total += ((cpu ? row.cpu : row.watts) ?? 0) * Double(count)
        }
        return n == 0 ? nil : total / Double(n)
    }
}

package final class HistoryStore {
    private let db: OpaquePointer
    private let path: String
    private var failure: NSError {
        NSError(domain: "PowerWatch", code: Int(sqlite3_errcode(db)),
                userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
    }

    package init(path: String) throws {
        var handle: OpaquePointer?
        guard sqlite3_open(path, &handle) == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw CocoaError(.fileWriteUnknown)
        }
        db = handle
        self.path = path
        sqlite3_busy_timeout(db, 1000)
        try exec("""
            PRAGMA journal_mode=WAL;
            PRAGMA secure_delete=ON;
            PRAGMA wal_autocheckpoint=64;
            PRAGMA journal_size_limit=262144;
            CREATE TABLE IF NOT EXISTS samples (
                minute INTEGER PRIMARY KEY, ac INTEGER NOT NULL, watts REAL, cpu REAL,
                swap INTEGER, pressure INTEGER NOT NULL, charge INTEGER, tests INTEGER,
                servers INTEGER, families TEXT NOT NULL, excluded INTEGER NOT NULL,
                alert TEXT NOT NULL, interval INTEGER NOT NULL);
            CREATE TABLE IF NOT EXISTS events (
                minute INTEGER, kind TEXT, PRIMARY KEY(minute,kind));
            """)
        let version = try prepare("PRAGMA user_version")
        guard sqlite3_step(version) == SQLITE_ROW else { sqlite3_finalize(version); throw failure }
        let schema = sqlite3_column_int(version,0)
        sqlite3_finalize(version)
        guard schema <= 1 else { throw NSError(domain:"PowerWatch", code:1, userInfo:[NSLocalizedDescriptionKey:"This database needs a newer version of PowerWatch."]) }
        if schema == 0 {
            try exec("""
                BEGIN IMMEDIATE;
                ALTER TABLE samples ADD COLUMN app_memory INTEGER;
                ALTER TABLE samples ADD COLUMN app_disk INTEGER;
                ALTER TABLE samples ADD COLUMN app_seconds REAL;
                ALTER TABLE samples ADD COLUMN app_cpu REAL;
                ALTER TABLE samples ADD COLUMN helper_cpu REAL;
                ALTER TABLE samples ADD COLUMN app_read INTEGER;
                ALTER TABLE samples ADD COLUMN app_written INTEGER;
                ALTER TABLE samples ADD COLUMN app_mw REAL;
                ALTER TABLE samples ADD COLUMN app_battery_mwh REAL;
                PRAGMA user_version=1;
                COMMIT;
                """)
        }
        try exec("""
            CREATE TABLE IF NOT EXISTS process_points (
                minute INTEGER, token INTEGER, mb INTEGER, cpu INTEGER, reading INTEGER, writing INTEGER,
                net INTEGER, children INTEGER, tty INTEGER, state INTEGER, hourly INTEGER,
                PRIMARY KEY(minute,token)) WITHOUT ROWID;
            CREATE INDEX IF NOT EXISTS process_launch ON process_points(token,minute);
            CREATE INDEX IF NOT EXISTS process_detail ON process_points(minute) WHERE hourly=0;
            CREATE TABLE IF NOT EXISTS episodes (
                token INTEGER, minute INTEGER, last INTEGER, data BLOB NOT NULL,
                PRIMARY KEY(token,minute)) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS process_choices (
                token INTEGER PRIMARY KEY, minute INTEGER, last INTEGER, data BLOB NOT NULL);
            CREATE TEMP TABLE live AS SELECT * FROM samples WHERE 0;
            CREATE TABLE IF NOT EXISTS display_metrics AS
                SELECT *, NULL AS watts5, NULL AS median7, NULL AS budget, NULL AS source_count
                FROM samples WHERE 0;
            """)
    }
    deinit { sqlite3_close(db) }

    private func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw failure }
        return stmt
    }

    package func insert(_ row: Sample, replace: Bool = true, live: Bool = false) throws {
        let table = live ? "live" : "samples"
        let stmt = try prepare("INSERT OR \(replace ? "REPLACE" : "IGNORE") INTO \(table) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)")
        defer { sqlite3_finalize(stmt) }
        let data: [Double?] = [Double(row.minute), row.ac ? 1 : 0, row.watts, row.cpu,
            row.swap.map(Double.init), Double(row.pressure), row.charge.map(Double.init),
            row.tests.map(Double.init), row.servers.map(Double.init)]
        for (i, value) in data.enumerated() {
            if let value { sqlite3_bind_double(stmt, Int32(i+1), value) }
        }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 10, row.families, -1, transient)
        sqlite3_bind_int(stmt, 11, row.excluded ? 1 : 0)
        sqlite3_bind_text(stmt, 12, row.alert, -1, transient)
        sqlite3_bind_int(stmt, 13, Int32(row.interval))
        if let app = row.overhead {
            let values: [Double?] = [Double(app.memory), app.disk.map(Double.init), app.seconds, app.cpu,
                                     app.helpers, app.read.map(Double.init), app.written.map(Double.init),
                                     app.milliwatts, app.batteryMWh]
            for (i, value) in values.enumerated() {
                if let value { sqlite3_bind_double(stmt, Int32(i+14), value) }
            }
        }
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure }
    }

    package func migrate(_ legacy: [String: Double]) throws {
        guard !legacy.isEmpty else { return }
        try exec("BEGIN IMMEDIATE")
        do {
            for (key, watts) in legacy {
                guard let minute = Int(key), watts.isFinite, watts >= 0 else { throw CocoaError(.fileReadCorruptFile) }
                var r = Reading()
                r.watts = watts
                try insert(Sample(r, minute: minute), replace: false)
            }
            let rows = try load(since: 0)
            let saved = Dictionary(uniqueKeysWithValues: rows.map { (String($0.minute), $0.watts) })
            guard legacy.allSatisfy({ saved[$0.key] == $0.value }) else { throw CocoaError(.fileReadCorruptFile) }
            try exec("COMMIT")
        } catch {
            try exec("ROLLBACK")
            throw error
        }
    }

    package func stats(at now: Int) throws -> [Bool:SourceStats] {
        let eligible = "excluded=0 AND watts IS NOT NULL AND minute BETWEEN \(now-10079) AND \(now)"
        let query = try prepare("""
            SELECT ac,min(minute),max(minute),count(*),count(*) FILTER(WHERE \(eligible))
            FROM samples WHERE minute <= \(now) GROUP BY ac
            """)
        defer { sqlite3_finalize(query) }
        var result = [Bool:SourceStats]()
        while true {
            switch sqlite3_step(query) {
            case SQLITE_ROW:
                let ac = sqlite3_column_int(query,0) != 0
                let n = Int(sqlite3_column_int(query,4))
                var median: Double?
                if n >= 60 {
                    let stmt = try prepare("""
                        SELECT avg(watts) FROM (
                            SELECT watts FROM samples WHERE ac=\(ac ? 1 : 0) AND \(eligible)
                            ORDER BY watts LIMIT \(n.isMultiple(of: 2) ? 2 : 1) OFFSET \((n-1)/2))
                        """)
                    defer { sqlite3_finalize(stmt) }
                    guard sqlite3_step(stmt) == SQLITE_ROW else { throw failure }
                    median = sqlite3_column_double(stmt,0)
                }
                result[ac] = SourceStats(first: Int(sqlite3_column_int64(query,1)), last: Int(sqlite3_column_int64(query,2)),
                                         count: Int(sqlite3_column_int64(query,3)), eligible: n, median: median)
            case SQLITE_DONE: return result
            default: throw failure
            }
        }
    }

    package func load(since minute: Int, until end: Int = Int.max, ac: Bool? = nil, bucket: Int = 1) throws -> [Sample] {
        let filter = "minute BETWEEN \(minute) AND \(end)" + (ac.map { " AND ac=\($0 ? 1 : 0)" } ?? "")
        let sql: String
        if bucket == 1 {
            sql = end == Int.max ? "SELECT * FROM samples WHERE \(filter) ORDER BY minute" : """
                SELECT * FROM (
                    SELECT *, \(Self.rolling), NULL, NULL, NULL FROM samples
                    WHERE minute BETWEEN \(minute-4) AND \(end) \(Self.recent)
                ) WHERE \(filter) ORDER BY minute
                """
        } else {
            // Reduce before decoding. Keep AC and battery distinct even in a mixed window.
            sql = """
                WITH grouped AS (
                    SELECT *, (minute-(\(minute)))/\(bucket) AS slot FROM samples WHERE \(filter)
                )
                SELECT max(minute), ac, avg(watts), avg(cpu),
                    max(swap), max(pressure), round(avg(charge)), round(avg(tests)), round(avg(servers)),
                    '', max(excluded), max(alert), \(bucket),
                    avg(app_memory), avg(app_disk), sum(app_seconds),
                    sum(app_cpu*app_seconds)/sum(app_seconds) FILTER (WHERE app_cpu IS NOT NULL),
                    sum(helper_cpu*app_seconds)/sum(app_seconds) FILTER (WHERE helper_cpu IS NOT NULL),
                    sum(app_read),sum(app_written),sum(app_mw*app_seconds)/sum(CASE WHEN app_mw IS NOT NULL THEN app_seconds END),
                    sum(app_battery_mwh),count(*),count(watts),count(cpu), \(minute) + slot*\(bucket),
                    count(*) OVER (PARTITION BY slot), row_number() OVER (PARTITION BY slot ORDER BY max(minute))
                FROM grouped GROUP BY slot, ac ORDER BY max(minute)
                """
        }
        return try read(sql, display: bucket == 1 && end != Int.max)
    }

    private func read(_ sql: String, display: Bool) throws -> [Sample] {
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        var rows = [Sample]()
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW: rows.append(Sample(stmt, display: display))
            case SQLITE_DONE: return rows
            default: throw failure
            }
        }
    }

    // Include four minutes before the left edge so panning never changes a point's average.
    private static let rolling = """
        CASE WHEN count(CASE WHEN interval=1 THEN watts END) OVER recent=5
             THEN avg(watts) OVER recent END
        """
    private static let recent = "WINDOW recent AS (PARTITION BY ac ORDER BY minute RANGE BETWEEN 4 PRECEDING AND CURRENT ROW)"

    package func save(_ episode: Episode) throws {
        let table = episode.choice == nil ? "episodes" : "process_choices"
        let stmt = try prepare("INSERT OR REPLACE INTO \(table) VALUES(?,?,?,?)")
        defer { sqlite3_finalize(stmt) }
        let data = try JSONEncoder().encode(episode)
        sqlite3_bind_int64(stmt,1,episode.key)
        sqlite3_bind_int64(stmt,2,Int64(episode.begin))
        sqlite3_bind_int64(stmt,3,Int64(max(episode.end,episode.labelMinute)))
        let result = data.withUnsafeBytes {
            sqlite3_bind_blob(stmt,4,$0.baseAddress,Int32(data.count),unsafeBitCast(-1,to:sqlite3_destructor_type.self))
        }
        guard result == SQLITE_OK, sqlite3_step(stmt) == SQLITE_DONE else { throw failure }
    }

    package func episodes(choices: Bool = false) throws -> [Episode] {
        let stmt = try prepare("SELECT data FROM \(choices ? "process_choices" : "episodes") ORDER BY minute")
        defer { sqlite3_finalize(stmt) }
        var result = [Episode]()
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW:
                guard let blob = sqlite3_column_blob(stmt,0) else { throw failure }
                let data = Data(bytes:blob,count:Int(sqlite3_column_bytes(stmt,0)))
                result.append(try JSONDecoder().decode(Episode.self,from:data))
            case SQLITE_DONE: return result
            default: throw failure
            }
        }
    }

    package func resetLearning() throws {
        try exec("BEGIN IMMEDIATE")
        do { try exec("DELETE FROM episodes; DELETE FROM process_choices; COMMIT") }
        catch { try exec("ROLLBACK"); throw error }
    }

    package struct Point: Identifiable {
        package let id: Int, memory: Int, cpu: Double, disk: Int, net: Int?, children: Int, terminal: Bool, hourly: Bool
    }

    package func points(_ token: Int64, since minute: Int) throws -> [Point] {
        let stmt = try prepare("SELECT * FROM process_points WHERE token=? AND minute>=? ORDER BY minute")
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt,1,token)
        sqlite3_bind_int64(stmt,2,Int64(minute))
        var result = [Point]()
        func value(_ i: Int32) -> Int { Int(sqlite3_column_int64(stmt,i)) }
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW:
                result.append(Point(id:value(0),memory:value(2),cpu:Double(value(3))/10,
                    disk:value(4)+value(5),net:sqlite3_column_type(stmt,6)==SQLITE_NULL ? nil : value(6),
                    children:value(7),terminal:value(8) != 0,hourly:value(10) != 0))
            case SQLITE_DONE: return result
            default: throw failure
            }
        }
    }

    private func recordSessions(_ tracker: SessionTracker, at minute: Int) throws {
        for episode in tracker.changes { try save(episode) }
        let stmt = try prepare("INSERT OR REPLACE INTO process_points VALUES(?,?,?,?,?,?,?,?,?,?,0)")
        defer { sqlite3_finalize(stmt) }
        for g in tracker.groups where g.savePoint && g.root.valid {
            sqlite3_reset(stmt)
            sqlite3_bind_int64(stmt,1,Int64(minute))
            sqlite3_bind_int64(stmt,2,g.id)
            let values: [Int?] = [g.memory,Int((g.cpu*10).rounded()),g.read,g.written,g.network,
                                  g.members.count-1,g.terminal ? 1 : 0,g.root.state.utf8.first.map(Int.init)]
            for (i, value) in values.enumerated() {
                if let value { sqlite3_bind_int64(stmt,Int32(i+3),Int64(value)) }
                else { sqlite3_bind_null(stmt,Int32(i+3)) }
            }
            guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure }
        }
        let cutoff = (minute/60-168)*60
        try exec("""
            INSERT OR REPLACE INTO process_points
            SELECT minute/60*60,token,round(avg(mb)),round(avg(cpu)),sum(reading),sum(writing),sum(net),
                max(children),max(tty),NULL,1 FROM process_points
            WHERE minute < \(cutoff) AND hourly=0 GROUP BY minute/60,token;
            DELETE FROM process_points WHERE minute < \(cutoff) AND hourly=0;
            """)
    }

    package func publish(_ row: Sample, record: Bool, budget: Double?, tracker: SessionTracker? = nil) throws -> (rows: [Sample], stats: [Bool:SourceStats]) {
        let end = row.minute
        try exec("BEGIN IMMEDIATE")
        do {
            if record {
                try insert(row)
                if let tracker { try recordSessions(tracker, at: end) }
            }
            let stats = try stats(at: end)
            try exec("DELETE FROM display_metrics")
            try insert(row, live: true)
            let stmt = try prepare("""
                INSERT INTO display_metrics
                WITH readings AS (
                    SELECT * FROM samples WHERE minute BETWEEN \(end-63) AND \(end-1)
                    UNION ALL SELECT * FROM live
                ), measured AS (
                    SELECT *, \(Self.rolling) AS watts5 FROM readings \(Self.recent)
                )
                SELECT *, CASE ac WHEN 1 THEN ? ELSE ? END, ?, count(watts) FILTER (WHERE minute > \(end-30)) OVER (PARTITION BY ac)
                FROM measured WHERE minute > \(end-60)
                """)
            defer { sqlite3_finalize(stmt) }
            if let ac = stats[true]?.median { sqlite3_bind_double(stmt,1,ac) }
            if let battery = stats[false]?.median { sqlite3_bind_double(stmt,2,battery) }
            if let budget { sqlite3_bind_double(stmt,3,budget) }
            guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure }
            let rows = try display()
            try exec("DELETE FROM live; COMMIT")
            return (rows, stats)
        } catch {
            try exec("ROLLBACK")
            throw error
        }
    }

    package func display() throws -> [Sample] {
        try read("SELECT * FROM display_metrics ORDER BY minute", display: true)
    }

    package func mark(_ event: String, at minute: Int) throws {
        let stmt = try prepare("INSERT OR IGNORE INTO events VALUES(\(minute),?)")
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, event, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure }
    }

    package func events(since minute: Int) throws -> [(Int,String)] {
        let stmt = try prepare("SELECT minute,kind FROM events WHERE minute >= \(minute) ORDER BY minute DESC")
        defer { sqlite3_finalize(stmt) }
        var rows = [(Int,String)]()
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW: rows.append((Int(sqlite3_column_int64(stmt,0)), String(cString: sqlite3_column_text(stmt,1))))
            case SQLITE_DONE: return rows
            default: throw failure
            }
        }
    }

    package func trim(before minute: Int) throws {
        if minute > Int.min { try prune(Int.min...(minute - 1)) }
    }

    package func prune(_ minutes: ClosedRange<Int>) throws {
        let predicate = "minute BETWEEN \(minutes.lowerBound) AND \(minutes.upperBound)"
        try exec("BEGIN IMMEDIATE")
        do {
            try exec("""
                DELETE FROM display_metrics WHERE EXISTS (SELECT 1 FROM samples WHERE \(predicate))
                    OR EXISTS (SELECT 1 FROM display_metrics WHERE \(predicate));
                DELETE FROM samples WHERE \(predicate);
                DELETE FROM events WHERE \(predicate);
                DELETE FROM process_points WHERE \(predicate);
                DELETE FROM process_points WHERE hourly=1 AND minute BETWEEN \(max(Int.min+59,minutes.lowerBound)-59) AND \(minutes.lowerBound) AND minute+59>=\(minutes.lowerBound);
                DELETE FROM process_choices WHERE \(predicate);
                DELETE FROM episodes WHERE minute<=\(minutes.upperBound) AND last>=\(minutes.lowerBound);
                COMMIT
                """)
        } catch {
            try exec("ROLLBACK")
            throw error
        }
    }

    package func compact() throws {
        try exec("VACUUM; PRAGMA wal_checkpoint(TRUNCATE)")
    }

    package func footprint() throws -> Footprint {
        let stmt = try prepare("SELECT (page_count-freelist_count)*page_size FROM pragma_page_count, pragma_freelist_count, pragma_page_size")
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { throw failure }
        let sizes = try ["","-wal","-shm"].map { suffix -> Int in
            let url = URL(fileURLWithPath: path + suffix)
            if !suffix.isEmpty && !FileManager.default.fileExists(atPath: url.path) { return 0 }
            guard let bytes = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize else { throw CocoaError(.fileReadUnknown) }
            return bytes
        }
        return Footprint(main: sizes[0], wal: sizes[1], shared: sizes[2],
                         used: Int(sqlite3_column_int64(stmt,0)), time: Date())
    }
}

package struct Forecast: Equatable {
    package let low: Int, high: Int, sessions: Int

    package init?(_ r: Reading, history: [Sample]) {
        guard r.external, let charge = r.level, let wh = r.fullWh, let cpu = r.cpu else { return nil }
        var groups = [[Double]]()
        var previous: Int?
        for row in history {
            guard !row.ac else { previous = nil; continue }
            if previous.map({ row.minute - $0 > row.interval + 1 }) ?? true { groups.append([]) }
            previous = row.minute
            guard !row.excluded, let power = row.watts, power > 0, let load = row.cpu,
                  abs(load - cpu) <= 10, row.tests == r.tests, row.servers == r.databases else { continue }
            groups[groups.count-1].append(power)
        }
        let means = groups.filter { $0.count >= 5 }.map { $0.reduce(0,+) / Double($0.count) }.sorted()
        guard means.count >= 3 else { return nil }
        sessions = means.count
        let available = wh * Double(charge) * 0.6
        low = Int(available / means[means.count * 3 / 4])
        high = Int(available / means[means.count / 4])
    }
}

package struct Footprint {
    package let main: Int, wal: Int, shared: Int, used: Int
    package let time: Date
    package var total: Int { main + wal + shared }
}

package struct Growth: Codable {
    package init() {}
    package private(set) var rates = [Double]()
    private var bytes: Int?
    private var minute: Int?
    package var hourly: Double? { rates.isEmpty ? nil : rates.reduce(0,+) / Double(rates.count) }

    package mutating func afterRetention(used: Int) {
        bytes = used
    }

    package mutating func record(used: Int, at now: Int, interval: Int, rebase: Bool = false) {
        defer { bytes = used; minute = now }
        guard !rebase, let bytes, let minute, used >= bytes,
              now > minute, now - minute <= interval + 1 else { return }
        rates.append(Double(used - bytes) * 60 / Double(now - minute))
        if rates.count > 60 { rates.removeFirst(rates.count - 60) }
    }
}

package struct PruneImpact {
    package let count: Int
    package let eventCount: Int
    package let description: String

    package init(_ range: ClosedRange<Int>, samples: [Sample], events: [(Int,String)], reading: Reading, now: Int) {
        let retained = samples.filter { !range.contains($0.minute) }
        count = samples.count - retained.count
        eventCount = events.filter { range.contains($0.0) }.count
        var notes = [String]()
        if count > 0 { notes.append("Power and app usage charts and the heatmap will lose this range.") }
        var baselineChanged = false
        for ac in [false,true] {
            let eligible = samples.filter { $0.ac == ac && !$0.excluded && $0.watts != nil && (now-10079...now).contains($0.minute) }
            let remaining = eligible.filter { !range.contains($0.minute) }.count
            let name = ac ? "AC" : "Battery"
            if remaining < eligible.count {
                baselineChanged = true
                if remaining < 60 {
                    notes.append("\(name) learning will have \(remaining) of 60 required readings.")
                } else {
                    notes.append("\(name) median and adaptive threshold may change. \(remaining) readings remain.")
                }
            }
        }
        if !baselineChanged {
            notes.append("Seven-day baselines stay unchanged.")
        }
        if samples.contains(where: { range.contains($0.minute) && !$0.ac && !$0.excluded && $0.cpu != nil && $0.watts != nil }) {
            if reading.external && Forecast(reading,history:samples) != nil && Forecast(reading,history:retained) == nil {
                notes.append("The current unplug forecast will disappear until enough sessions accumulate.")
            } else { notes.append("Fewer readings may reduce unplug forecast coverage.") }
        }
        description = notes.joined(separator: " ")
    }
}
