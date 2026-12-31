import AppKit
import UserNotifications
import PowerWatchCore

final class Monitor: ObservableObject {
    let store = UserDefaults.standard
    @Published var reading = Reading()
    @Published var rules = SessionRules()
    @Published private(set) var tracker = SessionTracker()
    @Published private(set) var learning = Learning([])
    @Published private(set) var reviewedAt: Date?
    @Published var requestedQuits = Set<Int64>()
    @Published var reminder = ""
    private var lastReview = Date.distantPast
    @Published var updated = Date()
    @Published var prefs: Preferences
    @Published var tab = 0 { didSet { updateDetail() } }
    @Published var baseline: Reading?
    @Published var report = ""
    @Published var busy = false
    @Published var reportReady = false
    @Published var error = ""
    @Published var login: Bool
    @Published private(set) var stats = [Bool: SourceStats]()
    @Published private(set) var revision = 0
    private(set) var samples = [Sample]()
    var sampleCount: Int { stats.values.reduce(0) { $0 + $1.count } }
    var oldest: Int? { stats.values.map(\.first).min() }
    @Published private(set) var events = [(Int, String)]()
    @Published private(set) var storage: Footprint?
    @Published var reviewingStorage = false { didSet { updateDetail() } }
    @Published var reviewMB: Int {
        didSet { store.set(reviewMB, forKey: "reviewMB") }
    }
    private(set) var growth: Growth
    var overLimit: Bool { reviewMB > 0 && (storage?.total ?? 0) >= reviewMB * 1_000_000 }
    private var database: HistoryStore?
    private var lastCutoff: Int?
    private var wasOverridden = false
    private(set) var display = [Sample]()
    var trend: Trend
    var changed: (() -> Void)?
    private(set) var sleeping = false
    private var lastCounters: ProcessCounters?
    private var conversations = ConversationReader()
    private var lastSample = Reading()
    private var alerts = Alerts()
    private var budget: UsageBudget
    private var child: Process?
    private var ledgerValid = true
    private var deadline: Timer?
    private var expiry: Timer?
    private var timedOut = false
    private var cancelled = false
    private let loginURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents/app.powerwatch.monitor.plist")

    init() {
        reviewMB = store.object(forKey: "reviewMB") as? Int ?? 10
        growth = Growth()
        do {
            if let data = store.data(forKey: "preferences") {
                prefs = try JSONDecoder().decode(Preferences.self, from: data)
            } else { prefs = Preferences() }
            if let data = store.data(forKey: "budget") {
                budget = try JSONDecoder().decode(UsageBudget.self, from: data)
            } else { budget = UsageBudget() }
        } catch {
            prefs = Preferences()
            budget = UsageBudget()
            ledgerValid = false
            self.error = "Could not read settings or usage limits. AI is disabled until local data is repaired."
        }
        trend = Trend(Reading())
        login = FileManager.default.fileExists(atPath: loginURL.path)
        do {
            if let data = store.data(forKey:"sessionRules") { rules = try JSONDecoder().decode(SessionRules.self,from:data) }
            tracker.protected = Set((store.stringArray(forKey:"protectedLaunches") ?? []).compactMap(Int64.init))
            lastReview = store.object(forKey:"lastReview") as? Date ?? .distantPast
            if let data = store.data(forKey:"growth") { growth = try JSONDecoder().decode(Growth.self, from:data) }
            let file = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                .appendingPathComponent("PowerWatch.sqlite")
            let db = try HistoryStore(path: file.path)
            if let old = store.dictionary(forKey: "watts") {
                guard let values = old as? [String: Double] else { throw CocoaError(.fileReadCorruptFile) }
                try db.migrate(values)
                store.removeObject(forKey: "watts")
            }
            let minute = Int(Date().timeIntervalSince1970 / 60)
            try db.trim(before: minute - prefs.days * 1440 + 1)
            stats = try db.stats(at: minute)
            events = try db.events(since: 0)
            database = db
            tracker.episodes = try db.episodes()
            tracker.choices = Dictionary(uniqueKeysWithValues:try db.episodes(choices:true).map { ($0.key,$0) })
            if rules.learning { learning = tracker.learning }
            mark("Launch")
            measure(rebase: true)
        } catch { self.error = "History unavailable. \(error.localizedDescription)" }
    }

    func startAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                let config: [String: Any] = ["Label": "app.powerwatch.monitor", "RunAtLoad": true,
                    "KeepAlive": ["SuccessfulExit": false], "ThrottleInterval": 60,
                    "ProgramArguments": [Bundle.main.executableURL!.path, "--login"]]
                let data = try PropertyListSerialization.data(fromPropertyList: config, format: .xml, options: 0)
                try FileManager.default.createDirectory(at: loginURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: loginURL, options: .atomic)
            } else { try FileManager.default.removeItem(at: loginURL) }
            login = enabled
        } catch { self.error = error.localizedDescription }
    }

    private func updateDetail() {
        // Only the forecast and the deletion preview need individual historical records.
        do { samples = tab == 4 || reviewingStorage ? try database?.load(since: 0) ?? [] : [] }
        catch { self.error = "Cannot read history. \(error.localizedDescription)" }
    }

    func rows(_ window: HistoryWindow) -> [Sample] {
        do {
            return try database?.load(since: window.end-window.span+1, until: window.end, ac: window.ac, bucket: window.bucket) ?? []
        } catch { self.error = "Cannot read chart. \(error.localizedDescription)"; return [] }
    }

    var cleanup: String {
        let keep = tracker.groups.filter { $0.protected || $0.kept || $0.kind == .waiting }
        let ids = keep.flatMap { $0.members.map { String($0.pid) } }.joined(separator:", ")
        let leads = tracker.groups.filter(\.candidate).prefix(8).map(\.evidence).joined(separator:"\n")
        let stamp = reviewedAt?.formatted(date:.numeric,time:.standard) ?? "unavailable"
        let details = "\nScheduled process check \(stamp). Never close these PIDs or descendants: \(ids.isEmpty ? "none flagged" : ids).\n\(leads)"
        return reading.prompt(at: updated) + details + "\n" + trend.summary + "\n" + prefs.extraPrompt
    }

    var overrideText: String {
        guard let end = prefs.expires, end > Date() else { return "" }
        let mode = !prefs.excluded.isEmpty ? "Hide \(prefs.excluded)" : prefs.pause ? "Alerts paused" : "\(prefs.temporaryWatts) W ceiling"
        return mode + (prefs.untilUnplugged ? " until unplugged" : " until " + end.formatted(date: Calendar.current.isDateInToday(end) ? .omitted : .abbreviated, time: .shortened))
    }

    func saveRules(previous: SessionRules) {
        do {
            store.set(try JSONEncoder().encode(rules), forKey:"sessionRules")
            let changedChat = rules.chatLabels != previous.chatLabels || rules.chatTimes != previous.chatTimes || rules.chatPreviews != previous.chatPreviews
            if changedChat { conversations = ConversationReader() }
            if changedChat || rules.learning != previous.learning || rules.idle != previous.idle {
                tracker.interrupt()
                reviewedAt = nil
                learning = rules.learning ? tracker.learning : Learning([])
            }
            if !rules.notifications && previous.notifications {
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers:["session-review"])
            }
            reminder = ""
            changed?()
        } catch { self.error = error.localizedDescription }
    }

    func setNotifications(_ enabled: Bool) {
        guard enabled else { rules.notifications = false; return }
        UNUserNotificationCenter.current().requestAuthorization(options:[.alert]) { allowed, failure in
            DispatchQueue.main.async {
                self.rules.notifications = allowed
                if !allowed { self.error = failure?.localizedDescription ?? "Allow PowerWatch notifications in macOS System Settings. Menu reminders still work." }
            }
        }
    }

    func feedback(_ task: TaskSample, _ choice: ProcessChoice) {
        guard let database, rules.learning else { return }
        var next = tracker
        guard let episode = next.record(choice,for:task,minute:Int(Date().timeIntervalSince1970/60)) else { return }
        do {
            try database.save(episode)
            tracker = next
            learning = next.learning
            reminder = ""
            changed?()
        } catch { self.error = "Could not save feedback. \(error.localizedDescription)" }
    }

    func protect(_ group: Session) {
        tracker.protect(group)
        store.set(tracker.protected.map(String.init),forKey:"protectedLaunches")
        reminder = ""
        changed?()
    }

    func resetLearning() {
        do {
            try database?.resetLearning()
            tracker.episodes = []
            tracker.choices = [:]
            tracker.interrupt()
            reviewedAt = nil
            learning = Learning([])
            reminder = ""
            changed?()
        } catch { self.error = "Could not clear learning. \(error.localizedDescription)" }
    }

    func points(_ token: Int64, since minute: Int) throws -> [HistoryStore.Point] {
        guard let database else { throw CocoaError(.fileReadUnknown) }
        return try database.points(token,since:minute)
    }

    private func reviewSessions(at now: Date, reading: Reading) {
        guard let total = tracker.reminderTotal(rules:rules,pressure:reading.pressure,paused:reading.paused) else {
            reminder = ""
            return
        }
        guard now.timeIntervalSince(lastReview) >= Double(rules.repeatHours * 3600) else { return }
        reminder = "\(total) MiB in quiet groups. Review before closing anything."
        lastReview = now
        store.set(now,forKey:"lastReview")
        if rules.notifications {
            let notice = UNMutableNotificationContent()
            notice.title = "Review quiet processes"
            notice.body = reminder
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:"session-review",content:notice,trigger:nil)) { failure in
                if let failure { DispatchQueue.main.async { self.error = failure.localizedDescription } }
            }
        }
    }

    func save() {
        store.set(try! JSONEncoder().encode(prefs), forKey: "preferences")
        refresh(reuse: true)
    }

    func stopOverride() {
        prefs.expires = nil
        save()
    }

    func mark(_ name: String) {
        if name == "Sleep" || name == "Wake" {
            sleeping = name == "Sleep"
            lastCounters = nil
            alerts.breakSequence()
            tracker.interrupt()
            reviewedAt = nil
            reminder = ""
        }
        guard let database else { return }
        let minute = Int(Date().timeIntervalSince1970 / 60)
        do {
            try database.mark(name, at: minute)
            events = try database.events(since: minute - prefs.days * 1440 + 1)
        } catch { self.error = "Could not save the event. \(error.localizedDescription)" }
    }

    func measure(scheduled: Bool = false, rebase: Bool = false) {
        guard let database else { return }
        do {
            let info = try database.footprint()
            if scheduled || rebase {
                growth.record(used: info.used, at: Int(info.time.timeIntervalSince1970/60), interval: prefs.interval, rebase: rebase)
                store.set(try JSONEncoder().encode(growth),forKey:"growth")
            }
            storage = info
        } catch { self.error = "Cannot measure database. \(error.localizedDescription)" }
    }

    func prune(_ range: ClosedRange<Int>?) {
        guard let database else { error = "History is unavailable."; return }
        let minutes = range ?? (0...Int.max)
        do { try database.prune(minutes) }
        catch { self.error = "History was not removed. \(error.localizedDescription)"; return }
        lastCutoff = nil
        tracker.interrupt()
        reviewedAt = nil
        reminder = ""
        tracker.choices = tracker.choices.filter { !minutes.contains($0.value.labelMinute) }
        tracker.episodes.removeAll { $0.begin <= minutes.upperBound && max($0.end,$0.labelMinute) >= minutes.lowerBound }
        learning = rules.learning ? tracker.learning : Learning([])
        events.removeAll { minutes.contains($0.0) }
        if range == nil {
            growth = Growth()
            store.removeObject(forKey: "watts")
            baseline = nil
            report = ""
            reportReady = false
        }
        do { try database.compact() }
        catch { self.error = "History removed. SQLite could not reclaim all space. \(error.localizedDescription)" }
        measure(rebase:true)
        lastCounters = nil
        refresh()
    }

    func refresh(scheduled requested: Bool = false, reuse: Bool = false) {
        guard !sleeping else { return }
        if !reuse { lastSample = sample() }
        var r = lastSample
        let now = Date()
        let sampledAt = reuse ? updated : now
        let minute = Int(sampledAt.timeIntervalSince1970 / 60)
        // A restart or wake can occur in a minute already recorded.
        let scheduled = requested && !stats.values.contains { $0.last == minute }
        let before = prefs.expires
        prefs.expire(at: now, external: r.external)
        if before != prefs.expires { store.set(try! JSONEncoder().encode(prefs), forKey: "preferences") }
        if expiry?.fireDate != prefs.expires {
            expiry?.invalidate()
            expiry = nil
            if let until = prefs.expires, !prefs.untilUnplugged {
                let timer = Timer(fire: until, interval: 0, repeats: false) { [weak self] _ in self?.refresh(reuse: true) }
                expiry = timer
                RunLoop.main.add(timer, forMode: .common)
            }
        }
        let cutoff = minute - prefs.days * 1440 + 1
        let recalculate = lastCutoff != cutoff
        if recalculate {
            do {
                try database?.trim(before: cutoff)
                if tracker.episodes.first.map({ $0.begin < cutoff }) == true || tracker.choices.values.contains(where:{ $0.labelMinute < cutoff }) {
                    tracker.choices = tracker.choices.filter { $0.value.labelMinute >= cutoff }
                    if tracker.groups.contains(where: { ($0.episode ?? Int.max) < cutoff }) { tracker.interrupt() }
                    tracker.episodes.removeAll { $0.begin < cutoff }
                    if rules.learning { learning = tracker.learning }
                }
                let trimmed = oldest.map { $0 < cutoff } == true || events.last.map { $0.0 < cutoff } == true
                events.removeAll { $0.0 < cutoff }
                if trimmed, let database { growth.afterRetention(used: try database.footprint().used) }
                lastCutoff = cutoff
            } catch { self.error = "Could not trim history. \(error.localizedDescription)" }
        }
        r.hours = prefs.hours
        let excluded = prefs.overriding(at: now)
        if wasOverridden != excluded { mark(excluded ? "Override on" : "Override off"); wasOverridden = excluded }
        prefs.configure(&r, typical: stats[r.external]?.median, now: now)
        let alert = scheduled && alerts.shouldShow(r, now: now, interval: prefs.interval)
        if scheduled, database != nil {
            let current = processCounters(onBattery: !r.external && r.watts != nil)
            measure()
            r.overhead = current?.usage(since: lastCounters, disk: storage?.total, interval: prefs.interval)
            lastCounters = current
        }
        let row = Sample(r, minute: minute, excluded: excluded, alert: alert, interval: prefs.interval)
        do {
            if let database {
                var next = tracker
                let initial = requested && reviewedAt == nil
                if scheduled || initial {
                    let chats = conversations.scan(r.tasks,rules:rules,now:now)
                    next.observe(r.tasks,minute:minute,interval:prefs.interval,rules:rules,record:scheduled,conversations:chats)
                }
                (display, stats) = try database.publish(row, record: scheduled, budget: r.fullWh.map { $0 / Double(r.hours) },tracker:next)
                if scheduled || initial {
                    if rules.learning && next.episodes.count != tracker.episodes.count { learning = next.learning }
                    requestedQuits.removeAll()
                    tracker = next
                    reviewedAt = now
                    if scheduled { reviewSessions(at:now,reading:r) }
                }
                if scheduled || recalculate { updateDetail() }
            }
        } catch {
            display = []
            tracker.interrupt()
            reviewedAt = nil
            reminder = ""
            self.error = "Cannot update power history. \(error.localizedDescription)"
        }
        if let current = display.last {
            r.watts = current.watts
            r.external = current.ac
            r.cpu = current.cpu
            r.pressure = Int32(current.pressure)
            r.level = current.charge
        }
        trend = Trend(r, rows: display, interval: prefs.interval)
        revision += 1
        if scheduled { measure(scheduled: true) }
        reading = r
        updated = sampledAt
        changed?()
        if alert && prefs.automatic && (!r.external || prefs.acAutomatic == true) && !excluded { analyze(incident: r.reason) }
    }

    var remaining: Int {
        max(0, prefs.dailyLimit - budget.attempts.filter { Date().timeIntervalSince($0) < 86400 }.count)
    }

    var cli: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [home + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/Applications/Codex.app/Contents/Resources"]
            .map { URL(fileURLWithPath: $0 + "/" + prefs.provider.lowercased()) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    func cancel() {
        if let child, child.isRunning { cancelled = true; child.terminate() }
    }

    func analyze(incident: String? = nil) {
        guard !busy else { return }
        guard ledgerValid else { error = "AI unavailable. Repair the local usage ledger first."; return }
        let provider = prefs.provider
        guard let url = cli else { error = "Install and sign in to the \(provider) CLI first."; return }
        guard budget.reserve(now: Date(), incident: incident, limit: prefs.dailyLimit) else {
            if incident == nil { error = "The rolling 24-hour limit has been reached." }
            return
        }
        store.set(try! JSONEncoder().encode(budget), forKey: "budget")
        guard store.synchronize() else { error = "Could not save the usage limit. Report cancelled."; return }
        let process = Process(), input = Pipe(), output = Pipe()
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        process.executableURL = url
        process.currentDirectoryURL = URL(fileURLWithPath: "/private/var/empty")
        process.environment = ["HOME": home, "USER": NSUserName(), "LOGNAME": NSUserName(), "SHELL": "/bin/zsh",
                               "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
                               "LANG": "en_US.UTF-8", "TMPDIR": NSTemporaryDirectory()]
        process.arguments = Provider.arguments(provider)
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let data = Data(Provider.prompt(reading, trend: trend).utf8)
        do {
            try process.run()
        } catch { self.error = "Could not launch \(provider). Check the CLI installation."; return }
        child = process
        timedOut = false
        cancelled = false
        busy = true
        reportReady = false
        report = ""
        deadline = Timer.scheduledTimer(withTimeInterval: 120, repeats: false) { [weak self] _ in
            self?.timedOut = true
            self?.cancel()
        }
        DispatchQueue.global(qos: .utility).async {
            try? input.fileHandleForWriting.write(contentsOf: data)
            input.fileHandleForWriting.closeFile()
            let result = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.deadline?.invalidate()
                self.child = nil
                self.busy = false
                let text = String(decoding: result.prefix(8192), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if self.cancelled {
                    self.report = self.timedOut ? "Report timed out." : "Report cancelled."
                } else if process.terminationStatus == 0 && !text.isEmpty {
                    self.report = "\(provider) · \(Date().formatted())\n\n" + text
                } else {
                    self.report = "No report from \(provider) (exit \(process.terminationStatus)). Check CLI sign-in, compatibility and usage limits."
                }
                self.reportReady = self.tab != 2
                self.changed?()
            }
        }
    }
}
