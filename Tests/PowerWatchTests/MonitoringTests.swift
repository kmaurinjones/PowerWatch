import XCTest
import SQLite3
import PowerWatchCore

final class MonitoringTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var reading: Reading {
        var r = Reading()
        r.readBattery(["CurrentCapacity": 65, "ExternalConnected": false, "Voltage": 12000,
                       "InstantAmperage": -2500, "AppleRawMaxCapacity": 5000])
        return r
    }

    func testBatteryMath() {
        XCTAssertEqual(reading.watts, 30)
        XCTAssertEqual(reading.fullWh, 60)
        XCTAssertEqual(reading.rate, "50%/h")
        XCTAssertEqual(reading.comparison, "3.0× goal")
    }

    func testPowerSource() {
        var r = Reading()
        r.readBattery(["Voltage": 12000, "ExternalConnected": true, "InstantAmperage": -500])
        XCTAssertEqual(r.draw, "Plugged in")
        XCTAssertNil(r.rate)
        XCTAssertNil(Reading().watts)
    }

    func testTrendDoesNotFillGaps() throws {
        let db = try HistoryStore(path: ":memory:")
        for minute in 1...60 {
            var r = reading
            r.watts = Double(minute)
            try db.insert(Sample(r, minute: minute))
        }
        let current = Sample(reading, minute: 61)
        let rows = try db.publish(current, record: false, budget: 10).rows
        let t = Trend(reading, rows: rows)
        XCTAssertEqual(t.averages[29], 52.8)
        XCTAssertEqual(t.typical, 30.5)
        XCTAssertEqual(t.target, 10)
        XCTAssertEqual(t.sampleCount, 30)
        XCTAssertEqual(rows, try db.display())
        XCTAssertEqual(try db.stats(at: 61)[false]?.count, 60)
        try db.prune(59...59)
        XCTAssertTrue(try db.display().isEmpty)
        let gap = Trend(reading, rows: try db.publish(current, record: false, budget: 10).rows)
        XCTAssertNil(gap.averages[29])
        XCTAssertNil(gap.typical)
    }

    func testAppAndWidgetReadTheSameMinutes() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let db = try HistoryStore(path: url.path)
        var r = reading
        r.external = true
        for minute in 1...65 {
            r.watts = Double(minute)
            try db.insert(Sample(r, minute: minute, excluded: minute == 64))
        }
        r.watts = 20.94
        let recorded = try db.publish(Sample(r, minute: 66), record: true, budget: 10)
        let rows = try HistoryStore(path: url.path).display()
        XCTAssertEqual(rows, recorded.rows)
        XCTAssertEqual(rows.count, 60)
        XCTAssertEqual(rows.first?.average5, 5)
        XCTAssertEqual(rows.last?.median7, recorded.stats[true]?.median)
        XCTAssertEqual(recorded.stats[true]?.eligible, 65)
        let compact = Trend(r, rows: rows)
        XCTAssertEqual(r.draw, "20.9 W")
        XCTAssertEqual(compact.sampleCount, 30)
        XCTAssertEqual(compact.averages[29], (62+63+64+65+20.94)/5)
        let overview = try db.load(since: 37, until: 66, ac: true)
        XCTAssertEqual(compact.averages, overview.map(\.average5))
        XCTAssertEqual(compact.recent, overview.map(\.watts))
        r.watts = 30.7
        let live = try db.publish(Sample(r, minute: 66), record: false, budget: 10)
        XCTAssertEqual(live.stats[true]?.count, recorded.stats[true]?.count)
        XCTAssertEqual(live.stats[true]?.median, recorded.stats[true]?.median)
        XCTAssertEqual(live.rows.last?.watts, 30.7)
        XCTAssertEqual(Trend(r, rows: live.rows).averageLabel, "56.9 W")
        XCTAssertEqual(try db.load(since: 66).first?.watts, 20.94)
        r.external = false
        let changed = try db.publish(Sample(r, minute: 67), record: true, budget: 10)
        XCTAssertNil(changed.rows.last?.average5)
        XCTAssertNil(changed.rows.last?.median7)
        XCTAssertEqual(Trend(r, rows: changed.rows).sampleCount, 1)
        try db.trim(before: 63)
        XCTAssertTrue(try db.display().isEmpty)
    }

    func testMissingWattsAndFiveMinuteCadenceBreakRollingAverage() throws {
        let db = try HistoryStore(path: ":memory:")
        for minute in 1...14 {
            var r = reading
            if minute == 5 { r.watts = nil }
            let row = Sample(r, minute: minute, interval: minute == 9 ? 5 : 1)
            let display = try db.publish(row, record: true, budget: 10).rows
            let trend = Trend(r, rows: display)
            XCTAssertEqual(trend.averages[29], minute == 14 ? 30 : nil)
            XCTAssertEqual(trend.averages[29], display.last?.average5)
            if minute == 13 {
                XCTAssertEqual(trend.averageLabel, "4/5 min")
                XCTAssertTrue(trend.summary.contains(trend.averageLabel))
            }
        }
        try db.prune(0...Int.max)
        XCTAssertTrue(try db.display().isEmpty)
    }

    func testAdaptationCannotNormalizeExtremeDrain() {
        let p = Preferences()
        var r = reading
        p.configure(&r, typical: 80, now: now)
        XCTAssertEqual(r.ceiling, 25)
        p.configure(&r, typical: 10, now: now)
        XCTAssertEqual(r.ceiling, 15)
    }

    func testOverrideExpiresAcrossRestart() throws {
        var p = Preferences()
        p.expires = now.addingTimeInterval(18000)
        var restored = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(p))
        var r = reading
        restored.configure(&r, typical: 10, now: now)
        XCTAssertEqual(r.ceiling, 45)
        restored.expire(at: now.addingTimeInterval(18000), external: false)
        restored.configure(&r, typical: 10, now: now.addingTimeInterval(18000))
        XCTAssertEqual(r.ceiling, 15)
        XCTAssertNil(restored.expires)
    }

    func testPauseAndUnplug() {
        var p = Preferences()
        p.pause = true
        p.untilUnplugged = true
        p.expires = .distantFuture
        var r = reading
        p.configure(&r, typical: nil, now: now)
        XCTAssertNil(r.reason)
        r.pressure = 4
        XCTAssertNotNil(r.reason)
        p.expire(at: now, external: false)
        XCTAssertNil(p.expires)
    }

    func testSustainedAndCooldown() {
        var a = Alerts()
        XCTAssertFalse(a.shouldShow(reading, now: now))
        XCTAssertTrue(a.shouldShow(reading, now: now.addingTimeInterval(60)))
        XCTAssertFalse(a.shouldShow(reading, now: now.addingTimeInterval(120)))
        XCTAssertFalse(a.shouldShow(reading, now: now.addingTimeInterval(5000)))
        XCTAssertTrue(a.shouldShow(reading, now: now.addingTimeInterval(5060)))
    }

    func testProcessFamiliesAndRedaction() {
        var r = reading
        r.readProcesses("""
        9999 1 80 3072 python3 /sample/private-name/python -m pytest
        9998 9999 20 1024 python3 python -m pytest
        9 1 4 4096 postgres /bin/postgres -D /tmp/sample
        10 1 2 2048 node node /sample/private-name/script.js
        11 1 1 128 vfkit vfkit
        12 1 1 128 Safari Safari
        13 1 1 128 com.docker.back Docker
        14 1 2 4500 personalname personalname
        """, excluding: [])
        XCTAssertEqual(r.tests, 1)
        XCTAssertEqual(r.databases, 1)
        XCTAssertEqual(r.activity, "1 Python test run · 1 temporary PostgreSQL server")
        XCTAssertEqual(r.workloads, ["Browser", "Docker", "Node", "VM", "PostgreSQL"])
        XCTAssertFalse(r.prompt(at: now).contains("private-name"))
        let prompt = Provider.prompt(r, trend: Trend(r))
        for value in ["9999", "personalname", "private-name", "/tmp", "script.js"] {
            XCTAssertFalse(prompt.contains(value))
        }
    }

    func testReportBudget() throws {
        var b = UsageBudget()
        XCTAssertTrue(b.reserve(now: now, incident: "power", limit: 2))
        XCTAssertFalse(b.reserve(now: now.addingTimeInterval(1799), incident: "power", limit: 2))
        XCTAssertTrue(b.reserve(now: now.addingTimeInterval(1800), incident: "power", limit: 2))
        var restored = try JSONDecoder().decode(UsageBudget.self, from: JSONEncoder().encode(b))
        XCTAssertFalse(restored.reserve(now: now.addingTimeInterval(6000), incident: nil, limit: 2))
        XCTAssertTrue(restored.reserve(now: now.addingTimeInterval(86400), incident: nil, limit: 2))
    }

    func testReportsAreOptInAndRestricted() {
        XCTAssertFalse(Preferences().automatic)
        let claude = Provider.arguments("Claude")
        XCTAssertEqual(claude[claude.firstIndex(of: "--tools")! + 1], "")
        XCTAssertTrue(claude.contains("--safe-mode"))
        let codex = Provider.arguments("Codex")
        for option in ["shell_tool", "apps", "plugins", "hooks", "unified_exec"] {
            XCTAssertEqual(codex[codex.firstIndex(of: option)! - 1], "--disable")
        }
        XCTAssertTrue(codex.contains("--ephemeral"))
    }

    func testSystemPowerAndAdapterStaySeparate() {
        var r = Reading()
        r.readBattery(["ExternalConnected": true, "InstantAmperage": 2200, "Voltage": 12800,
                       "AppleRawMaxCapacity": 5100, "BatteryData": ["AdapterPower": 49.2, "SystemPower": 19.3]])
        XCTAssertEqual(r.watts, 19.3)
        XCTAssertEqual(r.adapterWatts, 49.2)
        XCTAssertNil(r.rate)
        XCTAssertTrue(r.comparison.isEmpty)
        XCTAssertNil(Trend(r).target)
        var other = Reading()
        other.readBattery(["ExternalConnected": true, "BatteryData": ["AdapterPower": 80, "SystemPower": 1104635067]])
        XCTAssertNil(other.watts)
        XCTAssertNil(other.rate)
    }

    func testIndependentProfilesAndLegacySettings() throws {
        let old = try JSONEncoder().encode(Preferences())
        var prefs = try JSONDecoder().decode(Preferences.self, from: old)
        var r = reading
        r.external = true
        r.tests = 4
        prefs.configure(&r, typical: 8, now: now)
        XCTAssertNil(r.reason)
        XCTAssertTrue(r.ceiling.isInfinite)
        prefs.acWatts = 20
        prefs.configure(&r, typical: 8, now: now)
        XCTAssertEqual(r.reason, "High system power")
        prefs.acAdaptive = true
        prefs.configure(&r, typical: 14, now: now)
        XCTAssertEqual(r.ceiling, 21)
        r.external = false
        prefs.configure(&r, typical: 8, now: now)
        XCTAssertEqual(r.reason,"Overlapping test runs")
        XCTAssertEqual(r.ceiling,12)
    }

    func testHistoryImportRollsBackAndPersists() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let db = try HistoryStore(path: url.path)
            XCTAssertThrowsError(try db.migrate(["1":10, "2":20, "invalid":1]))
            XCTAssertTrue(try db.load(since:0).isEmpty)
            try db.migrate(["1":10,"2":20])
            try db.migrate(["1":10,"2":20])
            XCTAssertThrowsError(try db.migrate(["1":11,"3":30]))
            var r = reading
            r.external = true
            r.cpu = 13
            r.tests = 2
            r.sampled = true
            r.workloads = ["Browser","Node"]
            r.top = [("private-name", 99, "1234", 500)]
            try db.insert(Sample(r,minute:4,excluded:true))
            try db.mark("Launch", at:4)
        }
        let db = try HistoryStore(path:url.path)
        let rows = try db.load(since:0)
        XCTAssertEqual(rows.map(\.minute), [1,2,4])
        XCTAssertNil(rows[0].tests)
        XCTAssertEqual(rows[2].tests,2)
        XCTAssertEqual(rows[2].families,"Browser, Node")
        XCTAssertTrue(rows[2].excluded)
        XCTAssertTrue(rows[2].ac)
        try db.trim(before:3)
        XCTAssertEqual(try db.load(since:0).count,1)
        XCTAssertEqual(try db.events(since:0).first?.1,"Launch")
        try db.prune(0...Int.max)
        XCTAssertTrue(try db.events(since:0).isEmpty)
        XCTAssertTrue(try db.load(since:0).isEmpty)
    }

    func testForecastNeedsThreeComparableSessions() {
        var r = reading
        r.cpu = 12
        r.sampled = true
        r.level = 50
        var rows = [Sample]()
        for i in 0..<3 {
            for j in 0..<5 { rows.append(Sample(r,minute:i*20+j)) }
        }
        r.external = true
        XCTAssertNil(Forecast(r,history:Array(rows.dropLast())))
        XCTAssertEqual(Forecast(r,history:rows)?.low,60)
        r.cpu = 85
        XCTAssertNil(Forecast(r,history:rows))
    }

    func testGrowthIgnoresPrunesDropsAndGaps() throws {
        var growth = Growth()
        growth.record(used: 4096, at: 100, interval: 1)
        growth.record(used: 8192, at: 101, interval: 1)
        growth.record(used: 4096, at: 102, interval: 1, rebase:true)
        growth.record(used: 2048, at: 103, interval: 1)
        growth.record(used: 8192, at: 200, interval: 1)
        growth.record(used: 8192, at: 201, interval: 1)
        XCTAssertEqual(growth.rates.count,2)
        XCTAssertEqual(growth.hourly,4096*30)
        for i in 202...262 { growth.record(used:8192,at:i,interval:1) }
        XCTAssertEqual(growth.rates.count,60)
        XCTAssertEqual(growth.hourly,0)
        let restored = try JSONDecoder().decode(Growth.self,from:JSONEncoder().encode(growth))
        XCTAssertEqual(restored.rates,growth.rates)
    }

    func testPruneIsBoundedAndPreservesOtherRows() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:url) }
        let db = try HistoryStore(path:url.path)
        try db.migrate(["1":12, "2":22, "3":17, "4":31])
        try db.mark("Wake",at:3)
        try db.mark("Sleep",at:1)
        let sz = try db.footprint()
        XCTAssertGreaterThan(sz.main,0)
        XCTAssertGreaterThan(sz.used,0)
        XCTAssertEqual(sz.total,sz.main+sz.shared+sz.wal)
        try db.prune(2...3)
        try db.compact()
        XCTAssertEqual(try db.load(since:0).map(\.minute),[1,4])
        XCTAssertEqual(try db.events(since:0).map(\.1),["Sleep"])
        XCTAssertLessThanOrEqual(try db.footprint().total,sz.total)
    }

    func testPrunePreviewChecksEligibilityBySource() {
        let rows = (1...60).map { Sample(reading,minute:$0) }
        let plan = PruneImpact(2...3,samples:rows,events:[(2,"Launch")],reading:reading,now:60)
        XCTAssertEqual(plan.count,2)
        XCTAssertEqual(plan.eventCount,1)
        XCTAssertTrue(plan.description.contains("58 of 60"))
        let old = PruneImpact(2...3,samples:rows,events:[],reading:reading,now:11000)
        XCTAssertTrue(old.description.contains("unchanged"))
    }

    func testCopyUsesSnapshot() {
        var r = reading
        r.sampled = true
        r.top = [("worker", 74, "123", 420)]
        let text = r.prompt(at: now)
        XCTAssertTrue(text.contains(now.formatted(date: .abbreviated, time: .standard)))
        XCTAssertTrue(text.contains("worker (PID 123, 74% CPU)"))
        XCTAssertEqual(text, r.prompt(at: now))
        XCTAssertEqual(r.top.first?.pid, "123")
    }

    func testLearningExplainsCadenceAndUsesSeparateMedians() throws {
        var prefs = Preferences()
        XCTAssertTrue(prefs.learningText(count: 12, ac: false).contains("60 minutes on battery"))
        prefs.interval = 5
        XCTAssertTrue(prefs.learningText(count: 12, ac: true).contains("5 hours plugged in"))
        XCTAssertTrue(prefs.learningText(count: 59, ac: false).contains("5 more minutes"))
        let db = try HistoryStore(path: ":memory:")
        var r = reading
        try db.insert(Sample(r, minute: 1))
        try db.insert(Sample(r, minute: 10_100, excluded: true))
        try db.insert(Sample(Reading(), minute: 10_099))
        for i in 1...60 {
            r.watts = Double(i)
            try db.insert(Sample(r, minute: 10_100 + i))
        }
        r.external = true
        try db.insert(Sample(r, minute: 10_161))
        let stats = try db.stats(at: 10_161)
        XCTAssertEqual(stats[false]?.eligible, 60)
        XCTAssertEqual(stats[false]?.median, 30.5)
        XCTAssertNil(stats[true]?.median)
        try db.prune(10_101...10_101)
        XCTAssertNil(try db.stats(at: 10_161)[false]?.median)
    }

    func testUsageCountersAndBatteryBoundaries() throws {
        let start = ProcessCounters(time: 0, cpuSeconds: 1, childSeconds: 0, memory: 1, read: 4,
                                    written: 5, energy: 10, battery: true)
        var end = ProcessCounters(time: 60, cpuSeconds: 4, childSeconds: 0.6, memory: 7, read: 14,
                                  written: 30, energy: 3_600_000_010, battery: true)
        let usage = end.usage(since: start, disk: 100, interval: 1)
        XCTAssertEqual(usage.cpu, 5)
        XCTAssertEqual(usage.helpers, 1)
        XCTAssertEqual(usage.memory, 7)
        XCTAssertEqual(usage.disk, 100)
        XCTAssertEqual(usage.read, 10)
        XCTAssertEqual(usage.written, 25)
        XCTAssertEqual(usage.milliwatts, 60)
        XCTAssertEqual(usage.batteryMWh, 1)
        XCTAssertNil(end.usage(since: nil, disk: nil, interval: 1).cpu)
        let db = try HistoryStore(path: ":memory:")
        var r = reading
        r.overhead = usage
        try db.insert(Sample(r, minute: 10))
        XCTAssertEqual(try db.load(since: 0).first?.overhead, usage)
        try db.insert(Sample(r, minute: 11))
        let average = try db.load(since: 0, bucket: 15).first?.overhead
        XCTAssertEqual(average?.cpu, 5)
        XCTAssertEqual(average?.written, 50)
        XCTAssertEqual(average?.batteryMWh, 2)
        end = ProcessCounters(time: 300, cpuSeconds: 4, childSeconds: 0, memory: 8, read: 14,
                              written: 30, energy: 4000, battery: false)
        XCTAssertNil(end.usage(since: start, disk: nil, interval: 1).cpu)
        XCTAssertNil(end.usage(since: start, disk: nil, interval: 5).batteryMWh)
        let unsupported = ProcessCounters(time: 60, cpuSeconds: 0, childSeconds: 0, memory: 1,
                                          read: 0, written: 0, energy: 0, battery: true)
        XCTAssertNil(unsupported.usage(since: start, disk: nil, interval: 1).milliwatts)
    }

    func testBoundedChartQueriesKeepSourcesAndGaps() throws {
        XCTAssertEqual([30,60,1440,10080,43200].map { HistoryWindow(end: 100, span: $0).bucket }, [1,1,15,60,240])
        let db = try HistoryStore(path: ":memory:")
        var r = reading
        for minute in 1...62 {
            r.external = minute == 2
            r.watts = Double(minute)
            r.cpu = minute == 1 ? nil : Double(minute)
            if !(16...30).contains(minute) { try db.insert(Sample(r, minute: minute)) }
        }
        let rows = try db.load(since: 1, until: 61, bucket: 15)
        XCTAssertEqual(rows.map(\.bucketStart), [1,1,31,46,61])
        XCTAssertEqual(rows.map(\.count), [1,14,15,15,1])
        XCTAssertEqual(rows.map(\.plotMinute), [4,12,38,53,68])
        XCTAssertEqual(rows[0].watts, 2)
        XCTAssertTrue(rows[0].ac)
        let raw = try db.load(since: 1, until: 61)
        XCTAssertEqual(raw.count, 46)
        XCTAssertEqual(try XCTUnwrap(rows.mean(cpu: true)), try XCTUnwrap(raw.mean(cpu: true)), accuracy: 0.00001)
        XCTAssertEqual(try XCTUnwrap(rows.mean(cpu: false)), try XCTUnwrap(raw.mean(cpu: false)), accuracy: 0.00001)
        XCTAssertEqual(try db.load(since: 1, until: 61, ac: true, bucket: 15).count, 1)
        XCTAssertEqual(try db.load(since: 1, until: 61, ac: false, bucket: 60).count, 2)
        XCTAssertEqual(try db.load(since: 1, until: 61, ac: false, bucket: 240).count, 1)
    }

    func testUpgradeAndMonthResolution() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &handle), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(handle, """
            CREATE TABLE samples (minute INTEGER PRIMARY KEY, ac INTEGER, watts REAL, cpu REAL,
                swap INTEGER, pressure INTEGER, charge INTEGER, tests INTEGER, servers INTEGER,
                families TEXT, excluded INTEGER, alert TEXT, interval INTEGER);
            WITH RECURSIVE hours(n) AS (VALUES(0) UNION ALL SELECT n+1 FROM hours WHERE n<719)
            INSERT INTO samples SELECT n*60,0,10,NULL,NULL,1,NULL,NULL,NULL,'',0,'',1 FROM hours;
            """, nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_close(handle), SQLITE_OK)
        let db = try HistoryStore(path: url.path)
        XCTAssertEqual(try db.stats(at: 43199)[false]?.count, 720)
        let rows = try db.load(since: 0, until: 43199, bucket: 240)
        XCTAssertEqual(rows.count, 180)
        XCTAssertTrue(rows.allSatisfy { $0.overhead == nil && $0.watts == 10 && $0.count == 4 })
        try db.insert(Sample(reading, minute: 43199))
        XCTAssertEqual(try db.load(since: 43199).first?.watts, 30)
    }

    func testWhatsNewOncePerVersion() throws {
        let suite = "PowerWatch.test.\(UUID())"
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let releases = try Release.parse("""
            # Changelog
            ## 1.0.0 · 2026-12-30
            - **Updates** Automatic.
            ## 0.9.0 · 2026-12-29
            - **Settings** New.
            """)
        XCTAssertEqual(releases.map(\.id), ["1.0.0", "0.9.0"])
        XCTAssertEqual(releases.first?.changes.first?.title, "Updates")
        XCTAssertTrue(releases[1].isNew(in: store))
        releases[1].markSeen(in: store)
        XCTAssertTrue(releases[0].isNew(in: store))
        releases[0].markSeen(in: store)
        releases[0].markSeen(in: store)
        XCTAssertFalse(releases[0].isNew(in: store))
        XCTAssertFalse(releases[1].isNew(in: store))
        XCTAssertEqual(store.stringArray(forKey: "seenReleases"), ["0.9.0", "1.0.0"])
        XCTAssertThrowsError(try Release.parse("# Changelog\n## 1.0.0 · 2026-12-30\n- empty"))
    }

    func testReleaseMetadataAndUpdateDefaults() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let notes = try Release.parse(String(contentsOf: root.appendingPathComponent("CHANGELOG.md"), encoding: .utf8))
        let data = try Data(contentsOf: root.appendingPathComponent("Info.plist"))
        let info = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String:Any])
        let version = try XCTUnwrap(info["CFBundleShortVersionString"] as? String)
        XCTAssertEqual(notes.first?.id, version)
        XCTAssertTrue(notes.allSatisfy { !$0.changes.isEmpty })
        XCTAssertEqual(info["SUEnableSystemProfiling"] as? Bool, false)
        for key in ["SUAutomaticallyUpdate", "SUEnableAutomaticChecks", "SURequireSignedFeed",
                    "SURequireFeedBundleIdentifier", "SUVerifyUpdateBeforeExtraction"] {
            XCTAssertEqual(info[key] as? Bool, true, key)
        }
        let publicKey = try XCTUnwrap(info["SUPublicEDKey"] as? String)
        XCTAssertEqual(Data(base64Encoded: publicKey)?.count, 32)
        XCTAssertEqual(info["SUFeedURL"] as? String, "https://github.com/kmaurinjones/PowerWatch/releases/latest/download/appcast.xml")
    }

    func testSleepBreaksStreakWithoutResettingCooldown() {
        var alerts = Alerts()
        XCTAssertFalse(alerts.shouldShow(reading, now: now))
        alerts.breakSequence()
        XCTAssertFalse(alerts.shouldShow(reading, now: now.addingTimeInterval(60)))
        XCTAssertTrue(alerts.shouldShow(reading, now: now.addingTimeInterval(120)))
        alerts.breakSequence()
        XCTAssertFalse(alerts.shouldShow(reading, now: now.addingTimeInterval(180)))
        XCTAssertFalse(alerts.shouldShow(reading, now: now.addingTimeInterval(240)))
    }

    func testDayWithSleepAndChargerChanges() throws {
        let db = try HistoryStore(path: ":memory:")
        for minute in 0..<1440 {
            if (360..<840).contains(minute) { continue }
            var r = reading
            r.external = minute < 180 || minute >= 1080
            r.watts = r.external ? 30 : 10
            try db.insert(Sample(r, minute: minute))
        }
        let day = try db.load(since: 0, until: 1439, bucket: 15)
        XCTAssertEqual(day.count, 64)
        XCTAssertEqual(day.reduce(0) { $0 + $1.count }, 960)
        XCTAssertTrue(day.allSatisfy { $0.watts == ($0.ac ? 30 : 10) })
        for minute in [180, 840, 1080] {
            let transition = try db.load(since: minute, until: minute + 4)
            XCTAssertEqual(transition.map(\.average5), [nil, nil, nil, nil, minute == 1080 ? 30 : 10])
        }
        XCTAssertEqual(try db.stats(at: 1439)[true]?.eligible, 540)
        XCTAssertEqual(try db.stats(at: 1439)[false]?.eligible, 420)
    }
}

extension MonitoringTests {
    private func task(_ id: Int = 10, parent: Int = 1, start: Int64 = 1000, cpu: Double = 0,
                      net: Int? = nil, disk: Int = 0, state: String = "S", memory: Int = 300) -> TaskSample {
        TaskSample(pid:id,parent:parent,start:start,name:"fixture",family:id == 10 ? "Claude" : "Node",
                   state:state,terminal:true,memory:memory,cpu:0,seconds:cpu,read:disk,written:0,network:net)
    }

    func testSessionIdentityActivityAndNoTermination() throws {
        var t = SessionTracker()
        let rules = SessionRules()
        for m in stride(from:0,through:300,by:5) {
            t.observe([task(),task(11,parent:10)],minute:m,interval:5,rules:rules,record:true)
        }
        let group = try XCTUnwrap(t.groups.first)
        XCTAssertEqual(t.groups.count,1)
        XCTAssertEqual(group.members.count,2)
        XCTAssertEqual(group.quiet,300)
        XCTAssertEqual(group.memory,600)
        XCTAssertEqual(group.members.first?.quietMinutes,300)
        XCTAssertNil(t.reminderTotal(rules:rules,pressure:1,paused:false))
        XCTAssertEqual(t.reminderTotal(rules:rules,pressure:2,paused:false),600)
        XCTAssertNil(t.reminderTotal(rules:rules,pressure:4,paused:true))
        XCTAssertEqual(t.episodes.count,1)
        XCTAssertTrue(group.candidate)
        XCTAssertTrue(group.prompt(cleanup:false,date:now).contains("Investigate only"))
        XCTAssertTrue(group.prompt(cleanup:true,date:now).contains("independently confirmed"))
        XCTAssertNotNil(t.record(.quit,for:group.root,minute:300))
        XCTAssertNotNil(t.record(.keep,for:group.root,minute:300))
        XCTAssertEqual(t.learning.labels,1)
        XCTAssertFalse(t.groups[0].candidate)
        XCTAssertTrue(t.groups[0].prompt(cleanup:true,date:now).contains("Investigate only"))
        XCTAssertNil(t.record(.inspected,for:group.root,minute:300))
        XCTAssertEqual(t.learning.keeps,1)
        t.observe([task(),task(11,parent:10,cpu:17)],minute:305,interval:5,rules:rules,record:true)
        XCTAssertEqual(t.groups[0].kind,.waiting)
        XCTAssertTrue(t.episodes[0].resumed)
        XCTAssertEqual(t.groups[0].members.first?.quietMinutes,305)
        XCTAssertEqual(t.groups[0].members.last?.quietMinutes,0)
        t.protect(t.groups[0])
        t.observe([task(),task(11,parent:10,cpu:17)],minute:310,interval:5,rules:rules,record:true)
        XCTAssertEqual(t.groups[0].kind,.protected)
        XCTAssertFalse(t.groups[0].candidate)
        t.observe([task(start:2000)],minute:315,interval:5,rules:rules,record:true)
        XCTAssertNotEqual(t.groups[0].id,group.id)
        XCTAssertEqual(t.groups[0].kind,.unknown)
        XCTAssertFalse(t.groups[0].protected)
    }

    func testQuietBreaksOnGapsChangesAndMissingEvidence() {
        var t = SessionTracker()
        func scan(_ p: TaskSample, _ minute: Int) {
            t.observe([p],minute:minute,interval:1,rules:SessionRules(),record:true)
        }
        scan(task(),0)
        scan(task(),1)
        XCTAssertEqual(t.groups[0].quiet,1)
        scan(task(net:40),2)
        XCTAssertEqual(t.groups[0].kind,.active)
        scan(task(net:40,disk:1),3)
        XCTAssertEqual(t.groups[0].kind,.active)
        scan(task(net:40,disk:1,memory:321),4)
        XCTAssertEqual(t.groups[0].kind,.active)
        scan(task(net:40,disk:1),100)
        XCTAssertEqual(t.groups[0].quiet,0)
        t.interrupt()
        scan(task(),101)
        XCTAssertEqual(t.groups[0].quiet,0)
        scan(task(cpu:-1),102)
        XCTAssertEqual(t.groups[0].kind,.waiting)
        scan(task(state:"Z"),103)
        XCTAssertEqual(t.groups[0].kind,.zombie)
        XCTAssertTrue(t.episodes.isEmpty)
        XCTAssertEqual(TaskSample.family("node",arguments:"node /local/mcp-server"),"MCP")
        XCTAssertEqual(TaskSample.family("node",arguments:"node /local/codex"),"Codex")
    }

    func testSessionStorageRetentionAndReset() throws {
        let db = try HistoryStore(path:":memory:")
        var t = SessionTracker()
        func scan(_ minute: Int, _ save: Bool = true) throws {
            t.observe([task()],minute:minute,interval:5,rules:SessionRules(),record:save)
            _ = try db.publish(Sample(reading,minute:minute),record:save,budget:nil,tracker:t)
        }
        for m in stride(from:60,through:180,by:5) { try scan(m) }
        let token = task().id
        XCTAssertEqual(try db.episodes().count,1)
        try db.save(XCTUnwrap(t.record(.keep,for:task(),minute:180)))
        XCTAssertEqual(try db.episodes(choices:true).first?.close,false)
        let points = try db.points(token,since:0)
        XCTAssertEqual(points.first?.memory,300)
        XCTAssertLessThan(points.count,25)
        try scan(181,false)
        XCTAssertEqual(try db.points(token,since:0).count,points.count)
        try scan(11000)
        XCTAssertTrue(try XCTUnwrap(db.points(token,since:0).first).hourly)
        try db.prune(93...97)
        XCTAssertTrue(try db.episodes().isEmpty)
        XCTAssertFalse(try db.points(token,since:0).contains { $0.id == 60 })
        try db.save(try XCTUnwrap(t.episodes.first))
        try db.resetLearning()
        XCTAssertTrue(try db.episodes(choices:true).isEmpty)
        XCTAssertTrue(try db.episodes().isEmpty)
        XCTAssertFalse(try db.points(token,since:0).isEmpty)
        try db.prune(0...Int.max)
        XCTAssertTrue(try db.points(token,since:0).isEmpty)
    }

    func testSparsePIDChoices() throws {
        let db = try HistoryStore(path:":memory:")
        let child = task(11,parent:10)
        var t = SessionTracker()
        t.observe([task(),child],minute:1,interval:5,rules:SessionRules(),record:true)
        XCTAssertTrue(t.choices.isEmpty)
        try db.save(XCTUnwrap(t.record(.inspected,for:child,minute:2)))
        XCTAssertNil(t.record(.inspected,for:child,minute:3))
        XCTAssertEqual(t.learning.inspections,1)
        try db.save(XCTUnwrap(t.record(.cancelled,for:child,minute:4)))
        XCTAssertNil(t.record(.inspected,for:child,minute:5))
        XCTAssertEqual(t.learning.cancellations,1)
        XCTAssertEqual(t.learning.labels,0)
        XCTAssertFalse(t.groups[0].kept)
        XCTAssertEqual(try db.episodes(choices:true).map(\.choice),[.cancelled])
        try db.save(XCTUnwrap(t.record(.keep,for:child,minute:6)))
        XCTAssertTrue(t.groups[0].kept)
        XCTAssertEqual(t.learning.keeps,1)
        XCTAssertNil(t.choices[task().id])
        try db.save(XCTUnwrap(t.record(.quit,for:child,minute:7)))
        XCTAssertFalse(t.groups[0].kept)
        XCTAssertEqual(t.learning.labels,1)
        XCTAssertEqual(t.learning.keeps,0)
        XCTAssertEqual(t.learning.count,0)
        XCTAssertEqual(try db.episodes(choices:true).map(\.choice),[.quit])
        XCTAssertNil(t.record(.quit,for:task(11,parent:10,start:2000),minute:7))
        t.protect(t.groups[0])
        XCTAssertNil(t.record(.keep,for:child,minute:8))
        try db.prune(2...6)
        XCTAssertEqual(try db.episodes(choices:true).count,1)
        try db.trim(before:8)
        XCTAssertTrue(try db.episodes(choices:true).isEmpty)
    }

    func testConditionalReturnRateHandlesCensoring() throws {
        var t = SessionTracker()
        for m in stride(from:0,through:30,by:5) {
            t.observe([task()],minute:m,interval:5,rules:SessionRules(),record:true)
        }
        var examples = (0..<100).map { i -> Episode in
            var e = Episode(key:Int64(i),begin:100,family:"Claude",duration:30)
            e.duration = i < 20 ? 50 : i < 60 ? 80 : 180
            e.resumed = (20..<60).contains(i)
            return e
        }
        let estimate = try XCTUnwrap(Learning.returnRate(examples,group:t.groups[0]))
        XCTAssertEqual(estimate.rate,0.5,accuracy:0.00001)
        XCTAssertTrue(estimate.family)
        examples.removeLast(60)
        XCTAssertNil(Learning.returnRate(examples,group:t.groups[0]))
    }

    func testLearningGatesAndLaunchHoldout() throws {
        var data = (0..<2000).map { i -> Episode in
            var row = Episode(key:Int64(i),begin:i,family:"Codex",duration:30)
            if i < 300 {
                row.close = i.isMultiple(of:2)
                row.features = [1,0.25,row.close == true ? 3.0 : 0.1,0,0]
                row.labelMinute = i
            }
            if i < 300 && i.isMultiple(of:3) { row.features += [0.25,1,0] }
            return row
        }
        XCTAssertEqual(Learning([]).level,1)
        XCTAssertEqual(Learning(Array(data.prefix(50))).level,2)
        XCTAssertEqual(Learning(Array(data.prefix(200))).level,3)
        let medium = Learning(Array(data.prefix(500)))
        XCTAssertEqual(medium.level,4)
        var hint = Episode(key:3000,begin:10,family:"Codex",duration:30)
        hint.features = data[0].features
        hint.close = false
        hint.labelMinute = 10
        hint.choice = .inspected
        let weak = Learning(Array(data.prefix(500)),choices:[hint.key:hint])
        hint.choice = .cancelled
        let strong = Learning(Array(data.prefix(500)),choices:[hint.key:hint])
        XCTAssertEqual(strong.labels,medium.labels)
        XCTAssertEqual(strong.fit?.size,medium.fit?.size)
        XCTAssertLessThan(PreferenceFit.score(try XCTUnwrap(strong.fit).weights,hint.features),
                          PreferenceFit.score(try XCTUnwrap(weak.fit).weights,hint.features))
        hint.labelMinute = 290
        XCTAssertEqual(Learning(Array(data.prefix(500)),choices:[hint.key:hint]).fit?.weights,medium.fit?.weights)
        XCTAssertEqual(medium.progress,1)
        let trained = Learning(data)
        XCTAssertEqual(trained.level,5)
        XCTAssertEqual(trained.fit?.falsePositives,0)
        for i in 0..<300 { data[i].features = [1,0.5,0,0,0] }
        XCTAssertFalse(Learning(data).ready)
        for i in 0..<300 { data[i].close = true }
        XCTAssertNil(Learning(data).fit)
        var repeated = Array(repeating:data[0],count:500)
        for i in repeated.indices {
            repeated[i].labelMinute = i
            repeated[i].close = i.isMultiple(of:2)
        }
        XCTAssertNil(Learning(repeated).fit)
    }
}

extension MonitoringTests {
    func testConversationParsesSpeakersWithoutToolOrSystemText() throws {
        let records = Data("""
        {"type":"user","timestamp":"2026-01-01T10:00:00Z","message":{"role":"user","content":"Question"}}
        {"type":"assistant","timestamp":"2026-01-01T10:05:00.000Z","message":{"role":"assistant","stop_reason":"end_turn","content":[{"type":"text","text":"Answer"}]}}
        {"type":"assistant","timestamp":"2026-01-01T10:06:00Z","message":{"role":"assistant","content":[{"type":"tool_use","text":"internal"}]}}
        {"type":"user","timestamp":"2026-01-01T10:07:00Z","message":{"role":"user","content":[{"type":"tool_result","text":"internal"}]}}
        {"type":"user","timestamp":"2026-01-01T10:08:00Z","isMeta":true,"message":{"role":"user","content":"internal"}}
        {"broken"
        """.utf8)
        var chat = Conversation(id:"local",title:"Check the queue")
        chat.read(records,codex:false,previews:false,now:now)
        XCTAssertEqual(chat.turn,.finished)
        XCTAssertNil(chat.userPreview)
        XCTAssertNil(chat.assistantPreview)
        XCTAssertEqual(try XCTUnwrap(chat.assistant).timeIntervalSince(XCTUnwrap(chat.user)),300)
        var preview = Conversation(id:"local",title:"Check the\nqueue")
        preview.read(records,codex:false,previews:true,now:now)
        XCTAssertEqual(preview.title,"Check the queue")
        XCTAssertEqual(preview.userPreview,"Question")
        XCTAssertEqual(preview.assistantPreview,"Answer")
        XCTAssertNil(Conversation(id:"local",title:"https" + "://example.invalid/hidden").title)
        let rules = try JSONDecoder().decode(SessionRules.self,from:Data("""
        {"idle":30,"review":120,"minimum":250,"total":1024,"repeatHours":4,"learning":true,"reminders":true,"notifications":false}
        """.utf8))
        XCTAssertNil(rules.chatPreviews)
        XCTAssertEqual(rules,SessionRules())
    }

    func testCodexTurnPreventsQuietReviewUntilCompletion() {
        let records = Data("""
        {"timestamp":"2026-01-01T10:00:00Z","type":"event_msg","payload":{"type":"task_started"}}
        {"timestamp":"2026-01-01T10:00:01Z","type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"Question"}]}}
        {"timestamp":"2026-01-01T10:10:00Z","type":"response_item","payload":{"type":"message","role":"assistant","phase":"commentary","content":[{"type":"output_text","text":"Progress"}]}}
        """.utf8)
        var chat = Conversation(id:"fixture",title:"Pending")
        chat.read(records,codex:true,previews:true,now:now)
        XCTAssertEqual(chat.userPreview,"Question")
        XCTAssertEqual(chat.assistantPreview,"Progress")
        XCTAssertEqual(chat.turn,.working)
        var t = SessionTracker()
        for m in stride(from:0,through:150,by:5) {
            t.observe([task()],minute:m,interval:5,rules:SessionRules(),record:true,conversations:[task().id:[chat]])
        }
        XCTAssertTrue(t.episodes.isEmpty)
        XCTAssertFalse(t.groups[0].candidate)
        XCTAssertEqual(t.groups[0].kind,.waiting)
        var complete = Conversation(id:"fixture",title:"Pending")
        complete.read(Data("""
        {"timestamp":"2026-01-01T10:12:00Z","type":"event_msg","payload":{"type":"task_complete"}}
        """.utf8),codex:true,previews:false,now:now)
        XCTAssertEqual(complete.turn,.finished)
    }

    func testChatSignalsStayNumericAndSharedWorkersDoNotDoubleCount() throws {
        let root = task(), child = task(12,parent:10)
        var chat = Conversation(id:"sensitive-key",title:"Sensitive title")
        chat.assistant = Date(timeIntervalSince1970:50*60)
        chat.turn = .finished
        chat.assistantPreview = "Sensitive reply"
        var t = SessionTracker()
        for m in stride(from:60,through:90,by:5) {
            t.observe([root,child],minute:m,interval:5,rules:SessionRules(),record:true,conversations:[child.id:[chat]])
        }
        let g = try XCTUnwrap(t.groups.first)
        XCTAssertEqual(g.chatLabel,chat.title)
        XCTAssertEqual(g.features.count,PreferenceFit.inputs.count)
        XCTAssertEqual(g.features.last,1)
        let row = try XCTUnwrap(t.record(.keep,for:root,minute:90))
        let encoded = String(decoding:try JSONEncoder().encode(row),as:UTF8.self)
        for privateText in ["Sensitive title","Sensitive reply","sensitive-key"] {
            XCTAssertFalse(encoded.contains(privateText))
            XCTAssertFalse(g.prompt(cleanup:true,date:now).contains(privateText))
            XCTAssertFalse(g.evidence.contains(privateText))
        }
        chat.user = Date(timeIntervalSince1970:93*60)
        t.observe([root,child],minute:95,interval:5,rules:SessionRules(),record:true,conversations:[child.id:[chat]])
        XCTAssertTrue(t.episodes[0].resumed)
        XCTAssertEqual(t.groups[0].quiet,0)
        let other = Conversation(id:"other",title:"Older")
        t.observe([root,child],minute:100,interval:5,rules:SessionRules(),record:true,conversations:[child.id:[chat,other],root.id:[chat]])
        XCTAssertEqual(t.groups[0].memory,600)
        XCTAssertEqual(t.groups[0].chats.count,2)
        XCTAssertEqual(t.groups[0].chatLabel,chat.title)
        XCTAssertEqual(t.groups[0].features.count,5)
        XCTAssertFalse(t.groups[0].candidate)
    }
}

extension MonitoringTests {
    func testCostSplitUsesNearestWorkerAndReconcilesCPU() throws {
        var tracker = SessionTracker()
        var a = Conversation(id:"one",title:"A")
        var b = Conversation(id:"two",title:"B")
        a.pid = 12
        b.pid = 14
        let root = task(), worker = task(12,parent:10), nested = task(14,parent:12)
        let mapping = [worker.id:[a],nested.id:[b]]
        for m in [0,1] {
            let rows = [root,task(11,parent:10),worker,task(13,parent:12,cpu:Double(m)*6),nested,task(15,parent:14,cpu:Double(m)*3)]
            tracker.observe(rows,minute:m,interval:1,rules:SessionRules(),record:true,conversations:mapping)
        }
        let group = try XCTUnwrap(tracker.groups.first)
        let split = try XCTUnwrap(group.costs)
        XCTAssertEqual(split.shared.tasks.map(\.pid),[10])
        XCTAssertEqual(split.helpers.tasks.map(\.pid),[11])
        XCTAssertEqual(split.dedicated[12]?.tasks.map(\.pid),[12,13])
        XCTAssertEqual(split.dedicated[14]?.tasks.map(\.pid),[14,15])
        XCTAssertEqual(split.dedicated[12]?.cpu,10)
        XCTAssertEqual(split.dedicated[14]?.cpu,5)
        XCTAssertEqual(group.memory,split.shared.memory+split.helpers.memory+split.workers.memory)
        XCTAssertEqual(group.cpu,split.shared.cpu+split.helpers.cpu+split.workers.cpu,accuracy:0.0001)
    }

    func testCostSplitNeverDividesSharedWorkerOrAssignsMissingCounters() throws {
        var tracker = SessionTracker()
        var chats = (1...8).map { Conversation(id:String($0),title:"Private title") }
        for i in chats.indices { chats[i].pid = 11 }
        let worker = task(11,parent:10)
        tracker.observe([task(),worker,task(12,parent:11,cpu:-1)],minute:1,interval:1,rules:SessionRules(),
                        record:true,conversations:[worker.id:chats])
        let split = try XCTUnwrap(tracker.groups.first?.costs)
        XCTAssertTrue(split.dedicated.isEmpty)
        XCTAssertTrue(split.workers.tasks.isEmpty)
        XCTAssertEqual(split.shared.memory,600)
        XCTAssertEqual(split.helpers.tasks.map(\.pid),[12])
        XCTAssertTrue(split.helpers.partial)
    }

    func testMCPLaunchCountsPrivacyAndBoundaries() throws {
        var rows = [task(),task(11,parent:10)]
        for (pid,parent,command) in [
            (20,10,"npm exec @playwright/mcp@latest --browser webkit"),
            (21,20,"node /local/private/.bin/playwright-mcp --browser webkit"),
            (22,10,"npm exec @playwright/mcp@latest --browser webkit"),
            (23,22,"node /local/private/.bin/playwright-mcp --browser webkit"),
            (24,10,"npm exec @playwright/mcp@latest --browser chromium"),
            (25,11,"npm exec @playwright/mcp@latest --browser webkit"),
            (26,11,"node /local/private/rem.mjs mcp")
        ] {
            var p = task(pid,parent:parent,start:Int64(pid)*1000,memory:20)
            p.server = try XCTUnwrap(ServerCommand.detect("node",command[...]))
            rows.append(p)
        }
        var t = SessionTracker()
        t.observe(rows.reversed(),minute:1,interval:1,rules:SessionRules(),record:true)
        t.observe(rows,minute:6,interval:5,rules:SessionRules(),record:true)
        let tool = try XCTUnwrap(t.servers.first)
        XCTAssertEqual(tool.id,"Playwright")
        XCTAssertEqual(tool.launches.count,4)
        XCTAssertEqual(tool.parents,2)
        XCTAssertEqual(tool.repeats,1)
        XCTAssertEqual(tool.cost.tasks.count,6)
        XCTAssertEqual(tool.cost.memory,120)
        XCTAssertEqual(tool.launcherCost.memory,40)
        XCTAssertEqual(tool.repeatedIDs,[rows[4].id])
        XCTAssertEqual(tool.launches.first?.quiet,5)
        XCTAssertEqual(t.servers.count,2)
        XCTAssertTrue(tool.investigation.contains("Investigate only"))
        XCTAssertFalse(tool.investigation.contains("webkit"))
        XCTAssertFalse(tool.investigation.contains("private"))
        XCTAssertFalse(tool.investigation.contains("Playwright"))
        t.observe([task()],minute:11,interval:5,rules:SessionRules(),record:true)
        XCTAssertTrue(t.servers.isEmpty)
        t.interrupt()
        XCTAssertTrue(t.servers.isEmpty)
    }

    func testMCPDetectionIgnoresUnrelatedArguments() {
        XCTAssertNil(ServerCommand.detect("codex","codex app-server --plugin-mcp-launch-cwd /tmp"))
        XCTAssertNil(ServerCommand.detect("node","node app.js --folder /tmp/mcp-server"))
        XCTAssertNil(ServerCommand.detect("zsh","zsh -c echo chrome-devtools-mcp"))
        XCTAssertEqual(ServerCommand.detect("node","npm exec chrome-devtools-mcp@latest --isolated")?.name,"Chrome DevTools")
        XCTAssertEqual(ServerCommand.detect("node","chrome-devtools-mcp")?.name,"Chrome DevTools")
        XCTAssertEqual(ServerCommand.detect("node","node /tmp/node_modules/@modelcontextprotocol/server-filesystem/dist/index.js")?.name,"server-filesystem")
        XCTAssertEqual(ServerCommand.detect("node","node /tmp/claude-artifacts.mjs")?.name,"Claude Artifacts")
        XCTAssertEqual(ServerCommand.detect("python","python -m mcp-server-time")?.name,"mcp-server-time")
    }
}
