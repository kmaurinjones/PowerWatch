import SwiftUI
import PowerWatchCore

struct Dashboard: View {
    @ObservedObject var model: Monitor
    @ObservedObject var updates: Updates
    @State private var source = Source.all
    @State private var duration = 300
    @State private var custom = 90
    @State private var overrideMode = 0
    @State private var watts = 45
    @State private var hidden = ""
    @State private var confirm = ""
    @State private var copied = ""
    @State private var retention: Int?
    private var r: Reading { model.reading }
    private var p: Preferences { model.prefs }

    private let checks = [
        ("pmset -g batt", "Shows the power source, charge and macOS time estimate. It leaves power settings unchanged."),
        ("sysctl vm.swapusage", "Shows how much disk space macOS uses as extra memory. Compare this with memory pressure before closing anything."),
        ("ps -Arc -o pid,ppid,%cpu,rss,comm | head -12", "Lists the busiest processes with parent IDs and resident memory in KiB. Use this to trace a worker back to its app."),
        ("open -a 'Activity Monitor'", "Opens Activity Monitor so you can inspect CPU, Memory and Energy. It leaves every process running.")
    ]

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Picker("Section", selection: $model.tab) {
                    Text("Overview").tag(0)
                    Text("Activity").tag(3)
                    Text("Processes").tag(6)
                    Text("App usage").tag(5)
                    Text("Patterns").tag(4)
                    Text("Settings").tag(1)
                    Text("AI reports").tag(2)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 598).help("Processes groups development sessions and explains quiet periods. App usage measures PowerWatch itself.")
                Spacer()
                if model.tab == 6 {
                    Button("Preferences", systemImage:"slider.horizontal.3") { pane = "Processes"; model.tab = 1 }
                        .help("Adjust idle thresholds, reminders and local learning.")
                } else {
                    if model.reportReady { Button("Report ready") { model.tab = 2 }.help("Read the completed AI report.") }
                    else if updates.available != nil { Button("Update ready") { updates.controller.checkForUpdates(nil) }.help("Review the available version before restarting PowerWatch.") }
                    Button("Refresh", systemImage: "arrow.clockwise") { model.refresh() }.labelStyle(.iconOnly)
                        .keyboardShortcut("r").help("Update the live readings and rankings now. Only scheduled checks update Processes, add history or trigger alerts.")
                }
            }
            if !model.overrideText.isEmpty {
                HStack {
                    Label(model.overrideText, systemImage: "clock")
                    Spacer()
                    Button("End now") { model.stopOverride() }.help("Restore your usual warnings, rankings and learning now. Recorded history stays intact.")
                }.foregroundStyle(.secondary)
            }
            if model.overLimit && model.tab != 1 {
                HStack {
                    Text("Local history has reached \(model.reviewMB) MB.").foregroundStyle(.secondary)
                    Spacer()
                    Button("Review storage…") { model.reviewingStorage = true }
                }
            }
            switch model.tab {
            case 6: SessionsView(model:model)
            case 3: activity
            case 5: AppUsageView(model: model)
            case 4: Patterns(model: model)
            case 1: settings
            case 2: diagnostics
            default: overview
            }
            if !model.error.isEmpty {
                HStack { Text(model.error).foregroundStyle(.red); Spacer(); Button("Dismiss") { model.error = "" } }
            }
        }
        .padding(22).frame(width: 796, height: 722)
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: model.rules) { old,_ in model.saveRules(previous:old) }
        .onChange(of: model.tab) { _, tab in
            if tab == 6 { model.reminder = ""; model.changed?() }
            if tab == 2 { model.reportReady = false; model.changed?() }
        }
        .sheet(isPresented: $updates.showingNotes) { ReleaseNotes(updates: updates) }
        .sheet(isPresented: $model.reviewingStorage) { PruneSheet(model: model) }
        .alert(confirm, isPresented: Binding(get: { !confirm.isEmpty }, set: { if !$0 { confirm = "" } })) {
            if confirm == "Clear local history?" {
                Button("Clear", role: .destructive) { model.prune(nil) }
            } else if let retention {
                Button("Shorten retention",role:.destructive) { model.prefs.days = retention; self.retention = nil }
            } else if confirm == "Enable automatic reports?" {
                Button("Enable") { model.prefs.automatic = true; model.save() }
            } else {
                Button("Send once") { model.analyze() }
            }
            Button("Cancel", role: .cancel) { retention = nil }
        } message: {
            if confirm == "Clear local history?" {
                Text("This permanently removes readings, process history, learning feedback, app usage, events, comparisons and the current report. Usage limits stay in effect.")
            } else if let retention {
                Text("Readings and events older than \(retention) days will be removed permanently. Process history and learning progress may also shrink. Seven-day baselines stay unchanged.")
            } else {
                Text("The signed-in \(p.provider) CLI will receive the sanitized measurements shown here. This uses your account allowance. Reports are advisory only. Up to \(p.dailyLimit) attempts per rolling 24 hours, including manual reports.")
            }
        }
    }

    var overview: some View {
        VStack(alignment: .leading, spacing: 13) {
            Timeline(model: model, source: $source)
            Divider()
            HStack(spacing: 14) {
                Label(r.external ? "Now on AC" : r.watts == nil ? "Power unavailable" : "Now on battery", systemImage: r.external ? "powerplug" : "battery.75percent")
                    .fontWeight(.semibold)
                if r.watts != nil { Text(r.draw).bold() }
                if model.trend.interval == 1 { Text("5 min avg  \(model.trend.averageLabel)") }
                if let level = r.level { Text("\(level)% charged") }
                if let cpu = r.cpu { Text("CPU \(cpu, specifier: "%.0f")%") }
                Text("Memory \(r.memory)")
                Spacer()
                Text(model.updated, style: .time).foregroundStyle(.secondary)
            }.monospacedDigit()
            HStack {
                if let reason = r.reason {
                    Label(reason, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                } else {
                    Text(r.activity)
                }
                Spacer()
                Text(r.paused ? "Power warnings paused" : r.ceiling.isFinite ? String(format:"Alert at %.1f W", r.ceiling) : "Watt warnings off")
            }.foregroundStyle(.secondary)
            Spacer(minLength: 0)
            HStack {
                Button("Inspect activity") { model.tab = 3 }
                Spacer()
                Button(copied == "cleanup" ? "Copied" : "Copy cleanup prompt", systemImage: "doc.on.doc") {
                    copy(model.cleanup, as: "cleanup")
                }.buttonStyle(.borderedProminent).help("Copy the displayed system snapshot with process names and IDs. Only the clipboard changes.")
            }
        }
    }

    var activity: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(r.usage).font(.largeTitle.weight(.semibold)).monospacedDigit()
                Spacer()
                if r.external, let adapter = r.adapterWatts {
                    Text("Adapter   \(adapter, specifier: "%.1f") W").help("Adapter input can include battery charging.")
                }
                Text(r.comparison)
            }
            HStack {
                Text("System").font(.headline)
                Spacer()
                Text(model.updated, style: .time).foregroundStyle(.secondary)
            }
            HStack {
                Text(r.level.map { "Charge \($0)%" } ?? "No battery")
                Spacer()
                Text("Memory \(r.memory)").help("macOS measures whether available RAM can keep up with demand. Elevated pressure is more useful than a low free-memory number.")
                Spacer()
                Text("Swap " + (r.swapMiB.map { "\($0) MiB" } ?? "—")).help("Disk space used for memory pages. It may stay high after the load falls.")
            }.monospacedDigit()
            if r.sampled {
                Text(r.activity).help("Counts root Python test processes and temporary PostgreSQL server processes. An idle server may still be needed.")
                Text(r.workloads.sorted().joined(separator: "   ·   ")).foregroundStyle(.secondary).lineLimit(1).help("Detected process families. A running Docker helper does not imply an active container.")
            } else { Text("Process data unavailable") }
            Divider()
            if let before = model.baseline {
                Text("Before → now").font(.headline)
                Text("\(before.draw) → \(r.draw)   ·   CPU \(percent(before.cpu)) → \(percent(r.cpu))   ·   \(before.memory) → \(r.memory) pressure")
                Text("Swap \(before.swapMiB.map(String.init) ?? "—") → \(r.swapMiB.map(String.init) ?? "—") MiB   ·   Largest RSS \(before.largest.first?.mib ?? 0) → \(r.largest.first?.mib ?? 0) MiB")
                    .foregroundStyle(.secondary)
            } else {
                HStack { Text("Most CPU").font(.headline); Spacer(); Text("CPU per core    /    Resident").foregroundStyle(.secondary).help("100% means one busy CPU core. Resident memory includes shared pages, so avoid adding rows together.") }
                ForEach(r.top.prefix(3), id: \.pid) { proc in
                    HStack {
                        Text(proc.name)
                        Text(proc.pid).foregroundStyle(.secondary).help("Process ID at the last sample. Confirm identity before acting because macOS reuses IDs.")
                        Spacer()
                        Text("\(Int(proc.cpu))%").frame(width: 80, alignment: .trailing)
                        Text("\(proc.mib) MiB").frame(width: 92, alignment: .trailing)
                        if let task = r.tasks.first(where:{ String($0.pid) == proc.pid }),
                           let group = model.tracker.groups.first(where:{ $0.members.contains { $0.id == task.id } }) {
                            ProcessActions(model:model,task:task,locked:group.protected)
                        }
                    }.monospacedDigit()
                }
            }
            Spacer(minLength: 0)
            HStack {
                Button(model.baseline == nil ? "Start comparison" : "End comparison") {
                    model.baseline = model.baseline == nil ? r : nil
                }.help("Save the displayed snapshot in memory. Refresh after a change to compare the two readings.")
                Spacer()
                Button(copied == "cleanup" ? "Copied" : "Copy cleanup prompt", systemImage: "doc.on.doc") {
                    copy(model.cleanup, as: "cleanup")
                }.buttonStyle(.borderedProminent).help("Copy the displayed snapshot without refreshing it. Review the request before pasting.")
            }
        }
    }

    private func percent(_ n: Double?) -> String { n.map { "\(Int($0))%" } ?? "—" }

    private func copy(_ text: String, as id: String) {
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(text, forType: .string) { copied = id }
        else { model.error = "Could not write to the clipboard." }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = "" }
    }

    private func bytes(_ n: Int) -> String { n == 0 ? "0 B" : ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file) }

    @State private var pane = "General"

    var settings: some View {
        VStack(spacing: 6) {
            Picker("Settings", selection: $pane) {
                ForEach(["General", "On battery", "Plugged in", "Temporary override", "Processes", "Storage", "Updates"], id: \.self) { Text($0).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
                .help("Choose which PowerWatch preferences to edit. Switching sections leaves your power source and settings unchanged.")
            Form {
                switch pane {
                case "General": generalSettings
                case "On battery": powerSettings(ac: false)
                case "Plugged in": powerSettings(ac: true)
                case "Temporary override": temporarySettings
                case "Processes": SessionSettings(model:model)
                case "Updates": UpdateSettings(updates: updates)
                default: storageSettings
                }
            }.formStyle(.grouped).id(pane)
        }
        .onChange(of: model.prefs) { _, _ in model.save() }
    }

    @ViewBuilder private var generalSettings: some View {
        Section("Monitoring") {
            Toggle("Start at login", isOn: Binding(get: { model.login }, set: model.startAtLogin))
                .help("Start PowerWatch in the background the next time you sign in. Turning this off keeps the current session running.")
            Toggle("Show desktop widget", isOn: $model.prefs.showWidget)
                .help("Keep a movable panel behind your windows. Alerts never bring it forward. When hidden, PowerWatch still records readings and shows menu bar warnings.")
            Picker("Sample every", selection: $model.prefs.interval) {
                Text("1 minute").tag(1)
                Text("5 minutes").tag(5)
            }.pickerStyle(.segmented).help("Changing this restarts the timer. Five minutes means fewer checks, coarser history and a longer wait for warnings.")
            Text("Every \(p.interval == 1 ? "minute" : "5 minutes") while awake, PowerWatch saves a local reading of your Mac and its own resource use. Closing this window keeps it running. Quitting stops recording.")
            Text("Refresh updates the live view only. Copy cleanup prompt uses the last snapshot and leaves your Mac’s processes alone.")
                .foregroundStyle(.secondary)
        }
        Section("Clipboard") {
            TextField("Extra instructions for the cleanup prompt", text: $model.prefs.extraPrompt)
                .help("Appended only when you copy the cleanup prompt. Automatic reports never include these instructions.")
            Text("The prompt includes names and process IDs. Review it before pasting. Your assistant may stop jobs if you send it.")
                .foregroundStyle(.secondary)
        }
        Section("This Mac") {
            Text("\(ProcessInfo.processInfo.activeProcessorCount) cores  ·  \(ProcessInfo.processInfo.physicalMemory / 1073741824) GiB RAM  ·  \(r.fullWh.map { String(format: "%.1f Wh estimated", $0) } ?? "Capacity unavailable")  ·  \(r.cycleCount.map { "\($0) cycles" } ?? "Cycles unavailable")")
                .foregroundStyle(.secondary).help("macOS reports available CPU cores and RAM. The battery controller supplies charge cycles and an estimate of energy when full.")
            if let health = r.health {
                Text("Estimated battery health   \(health)% of design capacity")
                    .foregroundStyle(.secondary).help("Nominal charge capacity divided by the original capacity. macOS may use a different estimate.")
            }
        }
    }

    @ViewBuilder private func powerSettings(ac: Bool) -> some View {
        let count = model.stats[ac]?.eligible ?? 0
        let typical = model.stats[ac]?.median
        let mode = ac ? (p.acAdaptive == true ? 1 : p.acWatts == nil ? 0 : 2) : (p.adaptive ? 1 : 2)
        let limit = p.ceiling(ac: ac, capacity: r.fullWh, typical: typical)
        let delay = p.interval == 1 ? "one minute" : "five minutes"
        if !ac {
            Section("Battery life preference") {
                Stepper("I’d like a full battery to last   \(p.hours) \(p.hours == 1 ? "hour" : "hours")", value: $model.prefs.hours, in: 1...24)
                    .help("You choose how long you want to work between charges. More hours lowers your target watts and can lower a learned alert threshold. A fixed threshold stays the same.")
                Text("Six hours is the starting preference. Your choice sets the chart’s power budget. It never changes charging, Low Power Mode or system performance.")
                    .foregroundStyle(.secondary)
                if let capacity = r.fullWh {
                    LabeledContent("Your average power budget", value: String(format: "%.1f Wh ÷ %d h ≈ %.1f W", capacity, p.hours, capacity / Double(p.hours)))
                        .help("Estimated energy at full charge divided by your preferred hours. Actual runtime depends on how you use your Mac.")
                }
            }
        }
        Section(ac ? "Power alerts while plugged in" : "Power alerts on battery") {
            Picker("When to warn me", selection: Binding(get: { mode }, set: { value in
                if ac {
                    model.prefs.acAdaptive = value == 1
                    model.prefs.acWatts = value == 2 ? p.acWatts ?? 45 : nil
                } else { model.prefs.adaptive = value == 1 }
            })) {
                if ac { Text("Unlimited").tag(0) }
                Text("Learn").tag(1)
                Text("Fixed").tag(2)
            }.pickerStyle(.segmented)
                .help("Learn adjusts the warning threshold from this source’s usual power. Fixed uses a watt value you choose." + (ac ? " Unlimited turns off watt warnings." : "") + " None of these options limit how much power your Mac can use.")
            if mode == 0 {
                Text("Unlimited skips watt warnings while plugged in. PowerWatch still records available system watts and checks the warnings below.")
            } else if mode == 1 {
                if !ac {
                    Picker("Sensitivity", selection: $model.prefs.sensitivity) {
                        Text("Early (−20%)").tag(0.8)
                        Text("Balanced").tag(1.0)
                        Text("Relaxed (+25%)").tag(1.25)
                    }.pickerStyle(.segmented)
                        .help("Early lowers the Balanced threshold by 20%. Relaxed raises it by 25%. Neither changes your battery life preference.")
                }
                LabeledContent(model.overrideText.isEmpty ? "Warn at" : "Usual threshold", value: limit.isFinite ? String(format: "%.1f W", limit) : "Off while learning")
                    .help(ac ? "After 60 plugged-in readings with watts, warn at 1.5 times the seven-day median, with an 8 W minimum. No watt warnings without a power reading." :
                        "Balanced starts at 2.5 times your budget (25 W if capacity is unknown). After learning, use 1.5 times your seven-day median up to that starting value. Both have an 8 W minimum before sensitivity.")
                Text(p.learningText(count: count, ac: ac))
                    .help("Each scheduled check with a watt reading on this power source counts once. Past readings keep their original times. Changing the interval affects future checks only.")
                Text("Only scheduled watt readings count. Sleep, missing watts, manual refreshes and temporary overrides don’t count. Learn uses your typical draw over the last seven days.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Stepper("Warn at   \(ac ? p.acWatts ?? 45 : p.fixedWatts) W", value: Binding(get: {
                    ac ? p.acWatts ?? 45 : p.fixedWatts
                }, set: { if ac { model.prefs.acWatts = $0 } else { model.prefs.fixedWatts = $0 } }), in: 5...200)
                    .help("Warn when measured power reaches this many watts. Higher values mean fewer warnings. This does not throttle your Mac.")
                Text("This threshold stays fixed until you change it. PowerWatch keeps recording readings so you can switch back to Learn.")
            }
        }
        Section("Other warnings") {
            Toggle("Overlapping Python tests", isOn: Binding(get: { ac ? p.acTests == true : p.warnTests }, set: {
                if ac { model.prefs.acTests = $0 } else { model.prefs.warnTests = $0 }
            })).help("Warn when at least two separate Python test runs overlap. PowerWatch never pauses or stops a test.")
            Toggle("Elevated memory pressure", isOn: Binding(get: { ac ? p.acMemory != false : p.warnMemory }, set: {
                if ac { model.prefs.acMemory = $0 } else { model.prefs.warnMemory = $0 }
            })).help("Warn when macOS reports difficulty meeting memory demand. Critical pressure still triggers an immediate warning at the next check.")
            if ac {
                Toggle("Allow automatic AI reports while plugged in", isOn: Binding(get: { p.acAutomatic == true }, set: { model.prefs.acAutomatic = $0 }))
                    .disabled(!p.automatic).help("Enable automatic reports in AI diagnostics first. Both power sources share the same usage limit and send the same kinds of measurements.")
            }
            Text("Warnings need two checks \(delay) apart, except critical memory pressure. The same warning can repeat after 10 minutes.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var temporarySettings: some View {
        let name = hidden.trimmingCharacters(in: .whitespacesAndNewlines)
        Section("Change PowerWatch temporarily") {
            Text("Only PowerWatch changes. Your apps keep running, and macOS power, charging and performance settings stay as they are.")
            Picker("Action", selection: $overrideMode) {
                Text("Set watt warning").tag(0)
                Text("Pause warnings").tag(1)
                Text("Hide a process").tag(2)
            }.pickerStyle(.segmented).help("Choose one action. Nothing changes until you apply it. Applying another override replaces the active one.")
            switch overrideMode {
            case 0:
                Stepper("Warn at   \(watts) W", value: $watts, in: 5...200)
                    .help("Sets a temporary warning for both sources, even if plugged-in watt warnings are normally off.")
                Text("PowerWatch will warn at \(watts) W on either power source. A higher threshold allows heavier work before a warning. Test and memory warnings stay as configured.")
            case 1:
                Text("Pause power, overlapping test and elevated memory warnings on both power sources. Critical memory warnings stay on.")
            default:
                TextField("Exact process name", text: $hidden)
                    .help("Enter the name shown under Activity, without a PID. Matching ignores capitalization and applies to all processes with this name.")
                Text("Hide matches in CPU and memory rankings and the copied lists. The process keeps running and still counts toward system totals and warnings.")
            }
        }
        Section("Duration") {
            Picker("Restore my usual settings after", selection: $duration) {
                Text("30 minutes").tag(30)
                Text("1 hour").tag(60)
                Text("2 hours").tag(120)
                Text("5 hours").tag(300)
                Text("Custom").tag(0)
                if r.external { Text("Until unplugged").tag(-1) }
            }.help("Timed overrides include sleep and survive restarts. Until unplugged ends when a check detects battery use. Use End now to restore your preferences early.")
            if duration == 0 {
                Stepper("\(custom) minutes", value: $custom, in: 5...1440, step: 5)
                    .help("Choose 5 minutes to 24 hours, in five-minute steps. The clock starts when you apply the override.")
            }
            Text("Recording continues. PowerWatch excludes these readings from learning and skips automatic AI reports until the override ends. Critical memory warnings stay on.")
                .foregroundStyle(.secondary)
            HStack {
                Text(duration == -1 ? "Ends when PowerWatch detects battery use." : "Starts immediately. You can end it early.")
                Spacer()
                Button(model.overrideText.isEmpty ? "Apply override" : "Replace override") {
                    model.prefs.pause = overrideMode == 1
                    model.prefs.excluded = overrideMode == 2 ? name : ""
                    model.prefs.temporaryWatts = watts
                    model.prefs.untilUnplugged = duration == -1
                    model.prefs.expires = duration == -1 ? .distantFuture : Date().addingTimeInterval(Double(duration == 0 ? custom : duration) * 60)
                }.disabled(overrideMode == 2 && name.isEmpty || duration == -1 && !r.external)
                    .help("Apply this action now. Your saved preferences return automatically at the end.")
            }
        }.onChange(of: r.external) { _, ac in if !ac && duration == -1 { duration = 300 } }
    }

    @ViewBuilder private var storageSettings: some View {
        Section("Storage") {
            if let info = model.storage {
                LabeledContent("Database on disk", value: bytes(info.total))
                    .help("Database \(bytes(info.main)), write-ahead log \(bytes(info.wal)), shared memory \(bytes(info.shared)). SQLite can reuse this space.")
                HStack {
                    Text("Measured \(info.time.formatted(date:.abbreviated,time:.standard))").foregroundStyle(.secondary)
                    Spacer()
                    Button("Measure now") { model.measure() }.help("Check file sizes now without scanning processes or changing the growth average.")
                }
                LabeledContent("Average growth per hour", value: model.growth.hourly.map { bytes(Int($0.rounded())) + "/hour" } ?? "Collecting")
                    .help("Arithmetic mean of up to 60 measured hourly rates. Live pages exclude free space, the log and shared memory.")
                Text("Moving average over \(model.growth.rates.count) of 60 intervals. Excludes deletions, pruning and temporary log growth.")
                    .font(.callout).foregroundStyle(.secondary)
                Picker("Offer pruning at", selection: $model.reviewMB) {
                    Text("Off").tag(0)
                    ForEach([1, 5, 10, 25, 50, 100], id: \.self) { size in Text("\(size) MB").tag(size) }
                }.help("Show a reminder in PowerWatch at this size. This setting never deletes data.")
                HStack {
                    Text("\(model.sampleCount) \(model.sampleCount == 1 ? "sample" : "samples") · \(model.events.count) \(model.events.count == 1 ? "event" : "events")")
                    Spacer()
                    Button("Review and prune…") { model.reviewingStorage = true }
                        .disabled(model.sampleCount == 0 && model.events.isEmpty)
                        .help("Preview which readings, events, charts and estimates a date range affects. You’ll confirm before deleting anything.")
                }
            } else { Text("Storage measurements unavailable") }
        }
        Section("Local data") {
            Picker("Keep readings", selection: Binding(get: { p.days }, set: { days in
                let cutoff = Int(Date().timeIntervalSince1970/60) - days*1440 + 1
                if days < p.days && (model.oldest.map { $0 < cutoff } == true || model.events.contains { $0.0 < cutoff }) {
                    retention = days
                    confirm = "Shorten history to \(days) days?"
                } else { model.prefs.days = days }
            })) {
                Text("7 days").tag(7); Text("14 days").tag(14); Text("30 days").tag(30)
            }.help("PowerWatch permanently removes older readings and events on schedule. Shortening this window can remove data immediately.")
            Text("PowerWatch removes older history automatically. Shorter windows also shorten the charts and may reduce forecast accuracy.").foregroundStyle(.secondary)
            Button("Clear history…") { confirm = "Clear local history?" }.disabled(model.busy).help("Remove all stored readings and events, the comparison and the current report. Keep your settings and usage limits.")
        }
    }

    var diagnostics: some View {
        Form {
            if !model.report.isEmpty {
                Section("Last report") {
                    Text(verbatim: model.report).textSelection(.enabled)
                    Button("Dismiss report") { model.report = ""; model.reportReady = false }
                }
            }
            Section("Optional analysis") {
                Picker("Signed-in CLI", selection: $model.prefs.provider) {
                    Text("Codex").tag("Codex"); Text("Claude").tag("Claude")
                }.pickerStyle(.segmented).disabled(model.busy || p.automatic)
                .help("Choose the locally installed CLI. Turn off automatic reports before changing providers.")
                Toggle("Analyze sustained alerts automatically", isOn: Binding(get: { p.automatic }, set: { on in
                    if on { confirm = "Enable automatic reports?" } else { model.prefs.automatic = false; model.save() }
                })).disabled(model.cli == nil && !p.automatic)
                .help("When PowerWatch warns you, send the measurements below to your chosen provider. This uses your signed-in account. Plugged-in alerts need separate permission.")
                Stepper("Daily cap   \(p.dailyLimit) \(p.dailyLimit == 1 ? "report" : "reports")", value: $model.prefs.dailyLimit, in: 1...5).help("Includes failed and cancelled attempts for both providers over the last 24 hours.")
                Text("Uses your account. \(model.remaining) \(model.remaining == 1 ? "attempt" : "attempts") left in 24 hours. Automatic reports wait 30 minutes between similar alerts. PowerWatch never runs suggested commands.")
                    .foregroundStyle(.secondary)
            }
            Section("What leaves this Mac") {
                Text(Provider.prompt(r, trend: model.trend)).font(.callout).textSelection(.enabled)
                if model.cli == nil { Text("Install the selected CLI and sign in before requesting a report.").foregroundStyle(.orange) }
                if model.busy {
                    HStack { ProgressView().controlSize(.small); Text("Analyzing…"); Spacer(); Button("Cancel") { model.cancel() } }
                } else {
                    Button("Analyze now…") { confirm = "Send to \(p.provider)?" }
                        .disabled(model.cli == nil || model.remaining == 0).help("Ask for one explanation using the visible snapshot. You will confirm before any data is sent.")
                }
            }
            Section("Local checks to run yourself") {
                ForEach(checks, id: \.0) { cmd, purpose in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(cmd).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                            Spacer()
                            Button(copied == cmd ? "Copied" : "Copy") { copy(cmd, as: cmd) }
                                .help("Copy the command to the clipboard. Nothing runs.")
                        }
                        Text(purpose).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }.help(purpose)
                }
            }
        }.formStyle(.grouped)
        .onChange(of: model.prefs) { _, _ in model.save() }
    }
}

private struct PruneSheet: View {
    @ObservedObject var model: Monitor
    @Environment(\.dismiss) private var dismiss
    @State private var from: Date
    @State private var through: Date
    @State private var pending: ClosedRange<Int>?

    init(model: Monitor) {
        self.model = model
        let minute = min(model.samples.first?.minute ?? Int.max,model.events.last?.0 ?? Int.max)
        let oldest = minute == Int.max ? Date() : Date(timeIntervalSince1970:Double(minute*60))
        _from = State(initialValue:oldest)
        _through = State(initialValue:max(oldest, Date().addingTimeInterval(-7*86400)))
    }

    var body: some View {
        let start = Int(from.timeIntervalSince1970/60)
        let end = Int(through.timeIntervalSince1970/60)
        let range = start...max(start,end)
        let impact = PruneImpact(range,samples:model.samples,events:model.events,reading:model.reading,now:Int(Date().timeIntervalSince1970/60))
        VStack(alignment: .leading, spacing: 14) {
            Text("Review history").font(.title2.bold())
            Text("Choose the first and last minute to delete. Both are included.")
            DatePicker("From",selection:$from,in:...Date(),displayedComponents:[.date,.hourAndMinute])
            DatePicker("Through",selection:$through,in:...Date(),displayedComponents:[.date,.hourAndMinute])
            Divider()
            if start > end {
                Text("Choose an end time after the start.").foregroundStyle(.orange)
            } else {
                Text("Selected   \(impact.count) \(impact.count == 1 ? "reading" : "readings") · \(impact.eventCount) \(impact.eventCount == 1 ? "event" : "events")").bold()
                Text(impact.description).fixedSize(horizontal:false, vertical:true)
            }
            Text("This also removes process points, overlapping hourly summaries and idle episodes with their feedback. Learning progress may decrease. Settings and usage limits stay in place.")
                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Prune selected history…", role:.destructive) { pending = range }
                    .disabled(start > end || impact.count + impact.eventCount == 0)
            }
        }.padding(26).frame(width:500)
        .alert("Permanently delete this range?",isPresented: Binding(get:{pending != nil},set:{if !$0 { pending = nil }}),presenting:pending) { selected in
            Button("Delete",role:.destructive) { model.prune(selected); dismiss() }
            Button("Cancel",role:.cancel) {}
        } message: { _ in
            Text("\(from.formatted()) through \(through.formatted()). This cannot be undone.")
        }
    }
}
