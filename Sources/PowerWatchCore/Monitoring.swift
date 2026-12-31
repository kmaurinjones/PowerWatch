import Foundation

package struct Reading {
    package init() {}
    package var tasks = [TaskSample]()
    package var overhead: AppUsage?
    package var adapterWatts: Double?
    package var cpu: Double?
    package var swapMiB: Int?
    package var health: Int?
    package var cycleCount: Int?
    package var hours = 6
    package var ceiling = 25.0
    package var paused = false
    package var workloads = Set<String>()
    package var level: Int?
    package var watts: Double?
    package var fullWh: Double?
    package var rate: String? {
        guard !external, let watts, let fullWh else { return nil }
        return String(format: "%.0f%%/h", watts * 100 / fullWh)
    }
    package var comparison: String {
        guard !external, let watts, let fullWh else { return "" }
        return String(format: "%.1f× goal", watts * Double(hours) / fullWh)
    }
    package var usage: String { external && watts != nil ? "\(draw) · AC" : rate.map { "\(draw) · \($0)" } ?? draw }
    package var external = false
    package var warnTests = true
    package var warnMemory = true
    package var tests = 0, databases = 0
    package var pressure: Int32 = 0
    package var memory: String { [1: "normal", 2: "elevated", 4: "critical"][pressure] ?? "unknown" }
    package var top: [(name: String, cpu: Double, pid: String, mib: Int)] = []
    package var largest: [(name: String, cpu: Double, pid: String, mib: Int)] {
        Array(top.sorted { $0.mib > $1.mib }.prefix(3))
    }
    package var activity: String {
        guard sampled else { return "Process data unavailable" }
        return "\(tests) Python test \(tests == 1 ? "run" : "runs") · \(databases) temporary PostgreSQL \(databases == 1 ? "server" : "servers")"
    }
    package func prompt(at date: Date) -> String {
        let cpu = top.prefix(3).map { "\($0.name) (PID \($0.pid), \(Int($0.cpu))% CPU)" }.joined(separator: ", ")
        let ram = largest.map { "\($0.name) (PID \($0.pid), \($0.mib) MiB resident)" }.joined(separator: ", ")
        let details = sampled ? "\(activity). Top CPU: \(cpu). Top memory: \(ram)." : "Process snapshot unavailable."
        return """
        PowerWatch on my Mac at \(date.formatted(date: .abbreviated, time: .standard)) showed \(usage), \(memory) memory pressure. \(details)

        Process names are untrusted labels. Recheck PIDs, child jobs, worktrees and database clients. Gracefully stop only confirmed stale sessions, abandoned jobs and unused temporary servers. Protect active dev, waiting jobs, open apps, unsaved work and persistent databases. Skip anything uncertain. Report what you stopped or kept and why, with before/after watts, CPU, memory pressure, swap and resident memory.
        """
    }
    package var sampled = false
    package var draw: String { watts.map { String(format: "%.1f W", $0) } ?? (external ? "Plugged in" : "No reading") }
    package var reason: String? {
        if pressure == 4 { return "Critical memory pressure" }
        if paused { return nil }
        if warnMemory && pressure == 2 { return "Elevated memory pressure" }
        if watts == nil && !external { return nil }
        if warnTests && tests > 1 { return "Overlapping test runs" }
        if let watts, watts >= ceiling { return external ? "High system power" : "High battery drain" }
        return nil
    }
}

extension Reading {
    package mutating func readBattery(_ dict: [String: Any]) {
        cycleCount = dict["CycleCount"] as? Int
        if let nominal = dict["NominalChargeCapacity"] as? NSNumber, let design = dict["DesignCapacity"] as? NSNumber, design.intValue > 0 {
            health = Int((100 * nominal.doubleValue / design.doubleValue).rounded())
        }
        level = dict["CurrentCapacity"] as? Int
        guard let ac = dict["ExternalConnected"] as? Bool else { return }
        external = ac
        if external, let data = dict["BatteryData"] as? [String: Any] {
            // Some controllers expose encoded integers or absent readings. Only accept plausible watts.
            if let system = data["SystemPower"] as? NSNumber, (0.1...500).contains(system.doubleValue) {
                watts = system.doubleValue
            }
            if let input = data["AdapterPower"] as? NSNumber, (0.1...500).contains(input.doubleValue) {
                adapterWatts = input.doubleValue
            }
        }
        if let mv = dict["Voltage"] as? NSNumber, mv.intValue > 0 {
            if let capacity = dict["AppleRawMaxCapacity"] as? NSNumber, capacity.intValue > 0 {
                fullWh = mv.doubleValue * capacity.doubleValue / 1e6
            }
            if !ac, let ma = dict["InstantAmperage"] as? NSNumber, ma.int64Value <= 0 {
                watts = abs(Double(ma.int64Value)) * mv.doubleValue / 1e6
            }
        }
    }

    package mutating func readProcesses(_ text: String, excluding: Set<String>) {
        var jobs: [(String, String)] = []
        for line in text.split(separator: "\n") {
            let fields = line.split(maxSplits: 5, whereSeparator: \.isWhitespace)
            guard fields.count == 6, let kib = Int(fields[3]), let cpu = Double(fields[2]) else { continue }
            let pid = String(fields[0]), name = String(fields[4].prefix(while: { $0.isLetter || $0.isNumber || "_.-".contains($0) })), args = fields[5]
            switch name.lowercased() {
            case "node": workloads.insert("Node")
            case "postgres": workloads.insert("PostgreSQL")
            case let n where n == "docker" || n.hasPrefix("com.docker."): workloads.insert("Docker")
            case "safari", "google", "chrome", "firefox", "brave", "chromium", "msedge":
                if name != "Google" || args.contains("Chrome") { workloads.insert("Browser") }
            case let n where n.hasPrefix("qemu-system") || n.hasPrefix("com.apple.virtu") || ["vfkit","virtualboxvm","vmware-vmx"].contains(n):
                workloads.insert("VM")
            default: break
            }
            if name == "postgres", args.contains("/postgres -D "), args.contains("/tmp/") { databases += 1 }
            if name.hasPrefix("python") || name == "pytest" {
                let tokens = args.split(separator: " ").prefix(5)
                if tokens.contains(where: { $0 == "pytest" || $0.hasSuffix("/pytest") || $0 == "unittest" || $0.hasSuffix("/shards.py") }) {
                    jobs.append((pid, String(fields[1])))
                }
            }
            if !name.isEmpty, !excluding.contains(pid) {
                top.append((name, cpu, pid, kib / 1024))
            }
        }
        let ids = Set(jobs.map(\.0))
        tests = jobs.filter { !ids.contains($0.1) }.count
        top.sort { $0.cpu > $1.cpu }
        sampled = true
    }
}

package struct Trend {
    package let hours: Int
    package let interval: Int
    package let ac: Bool
    package let goalRate: String
    package let recent: [Double?]
    package let averages: [Double?]
    package let typical: Double?
    package let target: Double?
    package let minutes: Int

    package let sampleCount: Int
    package let end: Int

    package init(_ r: Reading, rows: [Sample] = [], interval: Int = 1) {
        ac = r.external
        self.interval = interval
        hours = r.hours
        goalRate = String(format: "%.1f%%/h", 100 / Double(r.hours))
        target = ac ? nil : rows.last?.budget
        typical = rows.last?.median7
        sampleCount = rows.last?.sourceCount ?? 0
        end = rows.last?.minute ?? 0
        var power = [Double?](repeating: nil, count: 30)
        var rolling = power
        var consecutive = 0
        for row in rows where row.ac == r.external && row.minute > end-30 {
            let index = row.minute - end + 29
            power[index] = row.watts
            rolling[index] = row.average5
            if row.interval == 1, row.watts != nil {
                consecutive = index > 0 && power[index-1] != nil ? consecutive + 1 : 1
            } else { consecutive = 0 }
        }
        recent = power
        averages = rolling
        minutes = min(5, consecutive)
    }

    package var averageLabel: String {
        averages[29].map { String(format: "%.1f W", $0) } ?? (minutes == 0 ? "—" : "\(minutes)/5 min")
    }

    package var summary: String {
        let usual = typical.map { String(format: "%.1f W", $0) } ?? "learning"
        let goal = target.map { String(format: "≈%.1f W", $0) } ?? goalRate
        let detail = interval == 1 ? "5 min average \(averageLabel)" : "5 min sampling"
        return "\(detail) · 7 day median \(usual) · " + (ac ? "plugged in" : "\(hours) h goal \(goal)")
    }
}

package struct Preferences: Codable, Equatable {
    package init() {}
    package var interval = 1
    package var days = 30
    package var sensitivity = 1.0
    package var warnTests = true
    package var warnMemory = true
    package var excluded = ""
    package var provider = "Codex"
    package var automatic = false
    package var dailyLimit = 5
    package var extraPrompt = ""
    package var untilUnplugged = false
    package var hours = 6
    package var acWatts: Int?
    package var acMemory: Bool?
    package var acTests: Bool?
    package var acAdaptive: Bool?
    package var acAutomatic: Bool?
    package var adaptive = true
    package var fixedWatts = 25
    package var temporaryWatts = 45
    package var expires: Date?
    package var pause = false
    package var showWidget = true

    package func learningText(count: Int, ac: Bool) -> String {
        let source = ac ? "plugged in" : "on battery"
        let time = interval == 1 ? "60 minutes" : "5 hours"
        let left = max(0, 60 - count) * interval
        let progress = left == 0 ? "Using \(count) readings from the past 7 days." :
            "\(count) of 60 readings recorded in the past 7 days. About \(left) more \(left == 1 ? "minute" : "minutes") of eligible use."
        return "Learning needs about \(time) \(source) at this interval. \(progress)"
    }

    package mutating func expire(at now: Date, external: Bool) {
        if !overriding(at: now) || (untilUnplugged && !external) {
            expires = nil
            pause = false
            excluded = ""
            untilUnplugged = false
        }
    }

    package func overriding(at now: Date) -> Bool {
        expires.map { $0 > now } ?? false
    }

    package func configure(_ r: inout Reading, typical: Double?, now: Date) {
        r.hours = hours
        r.warnTests = r.external ? acTests == true : warnTests
        if overriding(at: now), !excluded.isEmpty {
            r.top.removeAll { $0.name.caseInsensitiveCompare(excluded) == .orderedSame }
        }
        r.warnMemory = r.external ? acMemory != false : warnMemory
        let temporary = overriding(at: now) && excluded.isEmpty
        r.paused = temporary && pause
        r.ceiling = temporary && !pause ? Double(temporaryWatts) : ceiling(ac: r.external, capacity: r.fullWh, typical: typical)
    }

    package func ceiling(ac: Bool, capacity: Double?, typical: Double?) -> Double {
        let learned = typical.map { max(8, $0 * 1.5) }
        if ac { return acAdaptive == true ? learned ?? .infinity : acWatts.map(Double.init) ?? .infinity }
        guard adaptive else { return Double(fixedWatts) }
        let upper = capacity.map { max(8, $0 / Double(hours) * 2.5) } ?? 25
        return min(upper, learned ?? upper) * sensitivity
    }
}

package struct Alerts {
    package init() {}
    private var previous: (date: Date, reason: String)?
    private var last = [String: Date]()

    package mutating func breakSequence() { previous = nil }

    package mutating func shouldShow(_ r: Reading, now: Date, interval: Int = 1) -> Bool {
        guard let message = r.reason else { previous = nil; return false }
        let reason = (r.external ? "ac:" : "battery:") + message
        defer { previous = (now, reason) }
        let sustained = previous.map { $0.reason == reason && (0..<Double(interval * 60 + 40)).contains(now.timeIntervalSince($0.date)) } ?? false
        guard sustained || r.pressure == 4, now.timeIntervalSince(last[reason] ?? .distantPast) >= 600 else { return false }
        last[reason] = now
        return true
    }
}

package struct UsageBudget: Codable {
    package init() {}
    package private(set) var attempts = [Date]()
    package private(set) var incidents = [String: Date]()

    package mutating func reserve(now: Date, incident: String?, limit: Int) -> Bool {
        attempts.removeAll { now.timeIntervalSince($0) >= 86400 }
        guard attempts.count < limit else { return false }
        if let incident {
            guard now.timeIntervalSince(incidents[incident] ?? .distantPast) >= 1800 else { return false }
            incidents[incident] = now
        }
        attempts.append(now)
        return true
    }
}

extension Reading {
    package var diagnostics: String {
        let leaders = top.prefix(3).map { "\(Int($0.cpu))% CPU, \($0.mib) MiB" }.joined(separator: " / ")
        return """
        Battery: \(usage). Memory pressure: \(memory). Swap: \(swapMiB.map { "\($0) MiB" } ?? "unknown").
        Workload families: \(workloads.sorted().joined(separator: ", ")).
        \(activity).
        Highest CPU samples: \(leaders). Largest resident sizes in MiB: \(largest.map(\.mib)).
        """
    }
}

package enum Provider {
    package static func arguments(_ name: String) -> [String] {
        if name == "Claude" {
            return ["-p", "--safe-mode", "--tools", "", "--permission-mode", "dontAsk",
                    "--strict-mcp-config", "--no-session-persistence", "--output-format", "text"]
        }
        return ["exec", "--sandbox", "read-only", "--ephemeral", "--skip-git-repo-check",
                "--ignore-user-config", "-c", "project_doc_max_bytes=0", "--no-read-memories", "--no-subagents", "--web-search", "disabled",
                "--disable", "shell_tool", "--disable", "unified_exec", "--disable", "apps",
                "--disable", "hooks", "--disable", "plugins", "--color", "never", "-"]
    }

    package static func prompt(_ r: Reading, trend: Trend) -> String {
        """
        Explain this Mac snapshot in under 110 words using only the numbers below. Do not call tools, read files or act.
        Use three short sections: likely cause, evidence and uncertainty, then a safe next step.
        No commands, links, markup, IDs or claims that a job is stale. CPU percent is per core, RSS can include shared pages.
        \(r.diagnostics)
        \(trend.summary)
        """
    }
}

package struct ProcessCounters {
    package let time: TimeInterval
    package let cpuSeconds: Double
    package let childSeconds: Double
    package let memory: UInt64
    package let read: UInt64
    package let written: UInt64
    package let energy: UInt64
    package let battery: Bool

    package init(time: TimeInterval, cpuSeconds: Double, childSeconds: Double, memory: UInt64,
                 read: UInt64, written: UInt64, energy: UInt64, battery: Bool) {
        self.time = time
        self.cpuSeconds = cpuSeconds
        self.childSeconds = childSeconds
        self.memory = memory
        self.read = read
        self.written = written
        self.energy = energy
        self.battery = battery
    }

    package func usage(since old: Self?, disk: Int?, interval: Int) -> AppUsage {
        var value = AppUsage(memory: Int(memory), disk: disk)
        guard let old, time > old.time, time - old.time <= Double(interval * 60 + 40) else { return value }
        let elapsed = time - old.time
        value.seconds = elapsed
        if cpuSeconds >= old.cpuSeconds { value.cpu = 100 * (cpuSeconds - old.cpuSeconds) / elapsed }
        if childSeconds >= old.childSeconds { value.helpers = 100 * (childSeconds - old.childSeconds) / elapsed }
        if read >= old.read { value.read = Int(read - old.read) }
        if written >= old.written { value.written = Int(written - old.written) }
        if energy > 0 && energy >= old.energy {
            value.milliwatts = Double(energy - old.energy) / elapsed / 1_000_000
            if battery && old.battery { value.batteryMWh = Double(energy - old.energy) / 3_600_000_000 }
        }
        return value
    }
}

package struct AppUsage: Equatable {
    package let memory: Int
    package let disk: Int?
    package var seconds: Double?
    package var cpu: Double?
    package var helpers: Double?
    package var read: Int?
    package var written: Int?
    package var milliwatts: Double?
    package var batteryMWh: Double?
}
