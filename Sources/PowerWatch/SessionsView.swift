import SwiftUI
import PowerWatchCore

private extension WorkState {
    var tint: Color {
        switch self {
        case .active: .green
        case .waiting: .blue
        case .protected: .indigo
        case .review, .stale: .orange
        default: .secondary
        }
    }
}

struct SessionsView: View {
    @ObservedObject var model: Monitor
    @State private var query = ""
    @State private var filter = "Development"
    @State private var selected: Int64?
    @State private var showLearning = false
    @State private var reviewing = false
    @State private var skipped = Set<Int64>()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var learning: Learning { model.learning }

    private var rows: [Session] {
        model.tracker.groups.filter { g in
            if reviewing { return g.episode != nil && g.decision == nil && !skipped.contains(g.id) }
            let included = filter == "All" || (filter == "Development" && g.developer) ||
                (filter == "Review" && g.candidate) || (filter == "Protected" && g.protected)
            return included && (query.isEmpty || g.members.contains {
                $0.name.localizedCaseInsensitiveContains(query) || String($0.pid).contains(query) ||
                $0.family.localizedCaseInsensitiveContains(query)
            })
        }.sorted {
            if reviewing {
                let a = learning.priority($0), b = learning.priority($1)
                if a != b { return a > b }
            }
            if $0.candidate != $1.candidate { return $0.candidate }
            if $0.memory != $1.memory { return $0.memory > $1.memory }
            return $0.id < $1.id
        }
    }

    private var progress: some View {
        let queue = model.tracker.groups.filter { $0.episode != nil && $0.decision == nil }.count
        return VStack(alignment:.leading,spacing:9) {
            HStack {
                Image(systemName: learning.ready ? "checkmark.seal.fill" : "chart.bar.fill")
                    .foregroundStyle(.teal).symbolEffect(.bounce,value:learning.level)
                    .help("Milestones reflect your retained observations and feedback. Progress can fall when old examples expire.")
                Text("Level \(learning.level)  ·  \(learning.title)").font(.headline)
                    .help("Level 2 begins at 50 quiet episodes. Level 3 needs 200 episodes and 50 decisions. Higher levels require successful validation.")
                Text("\(Int(learning.progress * 100))%").monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                Button("Learning details") { showLearning = true }
                    .help("See the milestones, validation results and factors the model uses.")
                Button(reviewing ? "Finish review" : queue == 0 ? "Nothing to rate" : "Rate \(queue) sessions") {
                    skipped.removeAll()
                    reviewing.toggle()
                    selected = nil
                }.disabled(!reviewing && queue == 0)
                    .help("Review unlabeled idle episodes one at a time. Once a model is available, uncertain examples come first.")
            }
            HStack(spacing:3) {
                ForEach(0..<32,id:\.self) { i in
                    RoundedRectangle(cornerRadius:2).fill(.quaternary)
                        .overlay(alignment:.leading) {
                            GeometryReader { geo in
                                RoundedRectangle(cornerRadius:2).fill(Color.teal.gradient)
                                    .frame(width:geo.size.width * min(1,max(0,learning.progress*32-Double(i))))
                            }
                        }
                }
            }.frame(height:10).animation(reduceMotion ? nil : .easeOut(duration:0.45), value:learning.progress)
                .help("Half comes from 500 idle episodes and half from 100 decisions. Filling this bar starts eligibility for validation. It does not measure confidence.")
                .accessibilityElement().accessibilityLabel("Training data collected").accessibilityValue(learning.progress.formatted(.percent))
            HStack {
                Text("\(learning.count) / 500 episodes").help("One continuous quiet stretch counts once, however many times it’s sampled. Only development groups count.")
                Spacer()
                Text("\(learning.labels) / 100 decisions").help("Keep and Would close count equally. Changing an answer replaces it. Unsure contributes no label.")
                Spacer()
                Text(learning.ready ? "Validated preferences" : "General rules in use")
                    .help("Advice stays rule-based until the model beats both comparison rules on held-out launches with few false alarms.")
            }.font(.callout).foregroundStyle(.secondary)
        }.padding(13).background(.background,in:RoundedRectangle(cornerRadius:12))
    }

    var body: some View {
        let list = rows
        let group = selected == nil ? list.first : list.first { $0.id == selected }
        return VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("Processes").font(.title2.bold())
                Spacer()
                if let date = model.reviewedAt {
                    Text("Checked \(date.formatted(date:.omitted,time:.standard))  ·  every \(model.prefs.interval) min")
                        .foregroundStyle(.secondary).help("Only scheduled readings update this view. Sleep and gaps break quiet time.")
                }
            }
            if model.rules.learning {
                progress
                if learning.count == 0 {
                    Text("Keep and Would close unlock after \(model.rules.idle) quiet minutes in a development group. Both are feedback only.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            if reviewing {
                Text("\(list.count) remaining  ·  Each answer only trains your local model. Nothing closes.").font(.headline)
            } else {
                HStack {
                    Picker("Show", selection:$filter) {
                        ForEach(["Development","All","Review","Protected"],id:\.self) { Text($0).tag($0) }
                    }.labelsHidden().pickerStyle(.segmented)
                        .help("All shows your account’s processes. Development groups recognized tools with their descendants. Review shows large, long-idle groups. Protected groups stay out of cleanup.")
                    TextField("Name or PID",text:$query).textFieldStyle(.roundedBorder).frame(width:180)
                        .help("Matches any member of a group. A PID is the number macOS assigned to a process.")
                    Spacer()
                    Text("\(list.count)").foregroundStyle(.secondary).monospacedDigit()
                }
            }
            if list.isEmpty {
                ContentUnavailableView(reviewing ? "Review complete" : "No matching processes",systemImage:reviewing ? "checkmark.circle" : "magnifyingglass",
                    description:Text(reviewing ? "Use Finish review to return to your sessions." :
                        model.reviewedAt == nil ? "Waiting for the next scheduled check." :
                        filter == "Review" ? "No unprotected development tree meets both review thresholds." : "Try All or clear your search."))
            } else {
                HStack(alignment:.top,spacing:14) {
                    ScrollView {
                        LazyVStack(spacing:4) {
                            ForEach(list) { g in
                                Button { selected = g.id } label: {
                                    VStack(alignment:.leading,spacing:5) {
                                        HStack {
                                            Text(g.root.name).fontWeight(.semibold).lineLimit(1)
                                            Spacer()
                                            Text(g.complete ? "\(g.memory) MiB" : "Partial").monospacedDigit()
                                        }
                                        HStack(spacing:5) {
                                            Circle().fill(g.kind.tint).frame(width:7,height:7)
                                            Text(g.kind.rawValue).lineLimit(1)
                                            Spacer()
                                            Text("#\(String(g.root.pid))")
                                        }.font(.caption).foregroundStyle(.secondary)
                                    }.padding(10).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                    .background(group?.id == g.id ? Color.accentColor.opacity(0.15) : .clear,in:RoundedRectangle(cornerRadius:8))
                                    .help("\(g.reason) \(g.members.count) processes. Footprint is an estimate, not guaranteed savings.")
                            }
                        }
                    }.frame(width:229)
                    Divider()
                    if let group, let date = model.reviewedAt {
                        SessionDetail(model:model,group:group,stamp:date,reviewing:reviewing) { choice in
                            if choice != nil || !reviewing { model.feedback(group,choice) }
                            if reviewing { skipped.insert(group.id); selected = nil }
                        }.id(group.id)
                    } else {
                        ContentUnavailableView("Selection no longer visible",systemImage:"list.bullet",description:Text("Select a group to inspect its activity."))
                    }
                }
            }
            Text("Quiet time can include waiting for input or remote work. PowerWatch never closes processes.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .onChange(of:filter) { selected = nil }
        .onChange(of:query) { selected = nil }
        .onAppear { selected = list.first?.id }
        .sheet(isPresented:$showLearning) { LearningDetails(model:model) }
    }
}

private struct SessionDetail: View {
    @ObservedObject var model: Monitor
    let group: Session
    let stamp: Date
    let reviewing: Bool
    let feedback: (Bool?) -> Void
    @State private var expanded = false
    @State private var copied = ""
    @State private var span = 60
    @State private var points = [HistoryStore.Point]()
    @State private var hover: Int?
    private var end: Int { Int(stamp.timeIntervalSince1970/60) }

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:11) {
                HStack {
                    Text(group.root.name).font(.title3.bold()).lineLimit(1)
                    Text("PID \(String(group.root.pid))").foregroundStyle(.secondary)
                        .help("macOS can reuse an ID. PowerWatch also checks the launch time on every scan.")
                    Spacer()
                    Button(group.protected ? "Unprotect" : "Protect", systemImage:group.protected ? "lock.open" : "lock") { model.protect(group) }
                        .disabled(!group.root.valid)
                        .help("Exclude this launch and its tree from review and cleanup until you unprotect it or it exits. Monitoring continues.")
                }
                HStack {
                    Text(group.kind.rawValue).foregroundStyle(group.kind.tint).bold()
                    if group.quiet > 0 { Text("·  \(group.duration) quiet") }
                    Spacer()
                    Text(group.family).foregroundStyle(.secondary)
                }.help("Quiet means little CPU, no observed disk or network changes and less than 8 MiB growth. Sleep and missing checks break continuity.")
                Text(group.reason).fixedSize(horizontal:false,vertical:true)
                HStack {
                    Text(group.complete ? "\(group.memory) MiB" : "Partial memory").bold()
                        .help("Total physical footprint of the tree, including compressed pages. Closing it may release less.")
                    Text("\(group.growth >= 0 ? "+" : "")\(group.growth) MiB").foregroundStyle(.secondary)
                        .help("Footprint change since the previous comparable check. Zero is also shown on the initial check.")
                    Spacer()
                    Text(group.terminal ? "Terminal attached" : "No terminal seen").help("A terminal suggests possible interaction. Detached and remote work can continue without one.")
                }
                Text("\(group.cpu,specifier:"%.1f")% CPU  ·  Read \(bytes(group.read))  ·  Wrote \(bytes(group.written))  ·  Net \(group.network.map(bytes) ?? "—")")
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                    .help("CPU per core across the tree. Transfers are changes since a comparable scan. A dash means network activity was not measurable. The first check has no transfer baseline.")
                if group.episode != nil && model.rules.learning { decisions }
                history
                tree
                HStack {
                    Button(copied == "inspect" ? "Copied" : "Copy investigation") { copy(false) }
                        .help("Copies the displayed identity and evidence. Asks an external assistant to inspect only and leave all work untouched.")
                    Button(copied == "cleanup" ? "Copied" : "Copy cleanup request") { copy(true) }
                        .disabled(!group.candidate)
                        .help("Only available for review candidates. Pasting this can authorize another assistant to close a verified abandoned group. PowerWatch itself takes no action.")
                }
                Text("Pasting a cleanup request may let another assistant stop verified abandoned work.").font(.caption).foregroundStyle(.secondary)
            }.padding(.trailing,8).frame(maxWidth:.infinity,alignment:.leading)
        }
    }

    private var decisions: some View {
        VStack(alignment:.leading,spacing:7) {
            if let advice = model.learning.advice(group) { Text(advice).font(.callout.bold()) }
            if let estimate = Learning.returnRate(model.tracker.episodes,group:group) {
                Text("History  ·  \(estimate.rate.formatted(.percent.precision(.fractionLength(0)))) estimated to resume within 2h (\(estimate.count) \(estimate.family ? group.family : "pooled") episodes).")
                    .help("Based on earlier stretches lasting at least this long. A session that disappears contributes only while observed. This estimate cannot establish that work is abandoned.")
            }
            Text(group.decision.map { $0 ? "Your preference · Would close" : "Your preference · Keep" } ?? "Would you keep this session?").fontWeight(.medium)
            HStack {
                Button("Keep") { feedback(false) }.help("Label this episode Keep and exclude it from cleanup while it stays idle. Use Protect for the whole launch.")
                Button("Would close") { feedback(true) }.help("Record a preference only. Even a positive label never closes anything.")
                Button("Unsure") { feedback(nil) }.help("Skip this example or remove its current answer. This earns no progress.")
            }
            Text("Feedback only. Both choices count equally.").font(.caption).foregroundStyle(.secondary)
        }.padding(10).frame(maxWidth:.infinity,alignment:.leading).background(.background,in:RoundedRectangle(cornerRadius:8))
    }

    private func copy(_ cleanup: Bool) {
        let board = NSPasteboard.general
        board.clearContents()
        if board.setString(group.prompt(cleanup:cleanup,date:stamp),forType:.string) {
            copied = cleanup ? "cleanup" : "inspect"
            DispatchQueue.main.asyncAfter(deadline:.now()+2) { copied = "" }
        } else { model.error = "Could not write to the clipboard." }
    }

    private var history: some View {
        let point = hover.flatMap { minute in points.min { abs($0.id-minute) < abs($1.id-minute) } } ?? points.last
        return VStack(alignment:.leading,spacing:6) {
            HStack {
                Text("Tree activity").font(.headline)
                Spacer()
                Picker("Period",selection:$span) {
                    Text("1h").tag(60)
                    Text("24h").tag(1440)
                    Text("7d").tag(10080)
                    Text("30d").tag(43200)
                }.labelsHidden().pickerStyle(.segmented).frame(width:184)
                    .help("History for this launch only. Changes and hourly checkpoints are stored for seven days. Older points are hourly summaries.")
            }
            HStack {
                Text("● Memory").foregroundStyle(.teal)
                Text("● CPU").foregroundStyle(.orange)
                Spacer()
                Text("Separate scales").foregroundStyle(.secondary)
            }.font(.caption)
            Canvas { context,size in
                let peakMB = max(1,points.map(\.memory).max() ?? 0)
                let peakCPU = max(1,points.map(\.cpu).max() ?? 0)
                for p in points {
                    let x = max(1,(size.width-2)*CGFloat(p.id-end+span)/CGFloat(span))
                    let h = CGFloat(p.memory)/CGFloat(peakMB)*(size.height-8)
                    let y = size.height-CGFloat(p.cpu/peakCPU)*(size.height-8)-3
                    context.fill(Path(CGRect(x:x-1,y:size.height-h,width:2,height:max(1,h))),with:.color(.teal.opacity(0.72)))
                    context.fill(Path(ellipseIn:CGRect(x:x-2,y:y-2,width:4,height:4)),with:.color(.orange))
                }
                if hover != nil, let point {
                    let x = (size.width-2)*CGFloat(point.id-end+span)/CGFloat(span)
                    context.fill(Path(CGRect(x:x,y:0,width:1,height:size.height)),with:.color(.primary))
                }
            }.frame(height:68).background(.quaternary.opacity(0.4),in:RoundedRectangle(cornerRadius:5))
                .overlay { GeometryReader { geo in
                    Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                        if case let .active(p) = phase { hover = end-span+Int(p.x/geo.size.width*CGFloat(span)) }
                        else { hover = nil }
                    }
                }}
                .help("Left edge is the start of the selected period. Right edge is the last check. Each color scales to its own peak. Hover for the nearest recorded change. Blank space may mean no change or no observation.")
            if let p = point {
                let time = Date(timeIntervalSince1970:Double(p.id*60))
                Text("\(time.formatted(date:.abbreviated,time:.shortened))  ·  \(p.hourly ? "Hourly mean" : "Recorded")  ·  \(p.memory) MiB  ·  \(p.cpu,specifier:"%.1f")% CPU")
                Text("Disk \(bytes(p.disk))  ·  Network \(p.net.map(bytes) ?? "unavailable")  ·  \(p.children) descendants")
                    .foregroundStyle(.secondary)
                    .help("Disk reads plus writes and observed network traffic since the prior check. Network counters can reset or disappear when connections close. Hourly totals include only recorded changes.")
            } else { Text("No comparable points for this launch.").foregroundStyle(.secondary) }
        }.font(.callout).monospacedDigit()
        .task(id:"\(group.id)-\(end)-\(span)") {
            hover = nil
            do { points = try model.points(group.id,since:end-span+1) }
            catch { points = []; model.error = error.localizedDescription }
        }
    }

    private func bytes(_ n: Int) -> String {
        n == 0 ? "0 B" : ByteCountFormatter.string(fromByteCount:Int64(n),countStyle:.file)
    }

    private var tree: some View {
        let children = Dictionary(grouping:group.members,by:\.parent)
        var rows = [(TaskSample,Int)]()
        var pending = [(group.root,0)]
        var seen = Set<Int>()
        while let (p,depth) = pending.popLast(), seen.insert(p.pid).inserted {
            rows.append((p,depth))
            for child in children[p.pid,default:[]].reversed() { pending.append((child,depth+1)) }
        }
        return DisclosureGroup("Process tree  ·  \(group.members.count) total",isExpanded:$expanded) {
            VStack(alignment:.leading,spacing:6) {
                ForEach(rows,id:\.0.id) { task,depth in
                    HStack {
                        Text("\(depth > 0 ? "↳ " : "")\(task.name)  #\(String(task.pid))")
                            .padding(.leading,CGFloat(min(6,depth)*9)).lineLimit(1)
                        Spacer()
                        Text("\(task.cpu,specifier:"%.1f")%")
                        Text(task.quietMinutes.map { $0 == 0 ? "Busy" : "\($0)m quiet" } ?? "—")
                            .foregroundStyle(.secondary)
                            .help("Quiet time for this PID alone. A dash means there is no comparable previous reading.")
                        Text(task.valid ? "\(task.memory) MiB" : "—").frame(width:80,alignment:.trailing)
                    }.font(.callout).monospacedDigit()
                        .help("Parent PID \(task.parent). \(task.terminal ? "Terminal attached." : "No terminal seen.") State \(task.state) · R running, S sleeping, I idle, T stopped, U blocked, Z exited. CPU is a recent per-core reading. Memory is this process’s footprint.")
                }
            }
        }.help("Expand to inspect the parent and each descendant. Processes are counted once. A quiet parent may be waiting on an active child.")
    }
}

struct SessionSettings: View {
    @ObservedObject var model: Monitor
    @State private var details = false
    @State private var reset = false
    var body: some View {
        Section("Quiet time") {
            Stepper("Consider idle after \(model.rules.idle) min",value:$model.rules.idle,in:5...min(120,model.rules.review),step:5)
                .help("Starts an idle episode for recognized development trees. Changing this clears the current timer. Saved examples stay on this Mac.")
            Stepper("Review after \(model.rules.review) min",value:$model.rules.review,in:model.rules.idle...1440,step:15)
                .help("Quiet groups become potentially abandoned after this much continuous observed time. A waiting process can still be useful.")
            Stepper("Minimum tree footprint   \(model.rules.minimum) MiB",value:$model.rules.minimum,in:50...8192,step:50)
                .help("Review requires both the time and memory thresholds. Footprint includes visible descendants. Shared memory may stay in use.")
            Text("Checked every \(model.prefs.interval) min while awake. Thresholds apply on the next scheduled check. Missing activity can mean remote work, open clients or a wait for input.").foregroundStyle(.secondary)
        }
        Section("Review reminders") {
            Toggle("Show a menu bar reminder",isOn:$model.rules.reminders)
                .help("Adds a dot and a review message to PowerWatch. Opening Processes clears the reminder. No window opens and nothing stops.")
            if model.rules.reminders {
                Stepper("Combined review footprint   \(model.rules.total) MiB",value:$model.rules.total,in:128...32768,step:128)
                    .help("Sum of eligible groups, counting each process once. Elevated or critical memory pressure halves this threshold.")
                Stepper("Remind me at most once every \(model.rules.repeatHours) h",value:$model.rules.repeatHours,in:1...48)
                    .help("Applies to menu and macOS reminders. Pausing warnings suppresses these reminders.")
                Toggle("Also send macOS notifications",isOn:Binding(get:{ model.rules.notifications },set:model.setNotifications))
                    .help("Requires permission. Only the combined footprint appears. Names and PIDs stay out of notifications.")
            }
        }
        Section("Local learning") {
            Toggle("Learn from idle episodes and my feedback",isOn:$model.rules.learning)
                .help("Use a local survival estimate and logistic regression. Off pauses learning and hides predictions. Stored decisions expire with history.")
            Text("PowerWatch keeps changes and hourly checkpoints for seven days, then hourly summaries for the remaining history window. No session URLs, arguments or process names are saved.").foregroundStyle(.secondary)
            HStack {
                Button("Learning details") { details = true }.help("Review progress, evaluation results and the strongest model factors.")
                Button("Reset learning…",role:.destructive) { reset = true }
                    .help("Forget idle episodes and labels while keeping process charts and protected launches.")
            }.sheet(isPresented:$details) { LearningDetails(model:model) }
                .alert("Reset local learning?",isPresented:$reset) {
                    Button("Reset",role:.destructive) { model.resetLearning() }
                    Button("Cancel",role:.cancel) {}
                } message: { Text("This removes all idle episodes, labels and personalized estimates. Your process charts and protection settings stay intact.") }
        }
    }
}

private struct LearningDetails: View {
    @ObservedObject var model: Monitor
    @Environment(\.dismiss) var dismiss
    var body: some View {
        let m = model.learning
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("Learning your preferences").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).help("Return without changing settings.")
            }
            if !model.rules.learning { Text("Learning paused. Existing feedback stays until it expires or you reset it.") }
            Text("\(m.count) episodes   ·   \(m.keeps) Keep   ·   \(m.labels-m.keeps) Would close").font(.headline)
            Text("One continuous quiet period in a development tree counts once. Unsure adds no label. Sleep, missing checks and changes to the tree break a streak. Earlier examples expire with your history.")
            Divider()
            ForEach(Array(["Observing · Conservative rules from the first check.",
                "Recognizing patterns · 50 episodes. Estimate return within two hours when enough similar observations cover that window.",
                "Learning your habits · 200 episodes and 50 decisions. Train privately when both choices are represented.",
                "Personalized · 500 episodes, 100 decisions and a passing evaluation.",
                "Fine-tuned · 2,000 episodes, 300 decisions and a separate passing model for a family with at least 100 decisions."].enumerated()),id:\.offset) { index, text in
                Label(text,systemImage:index < m.level ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(index < m.level ? Color.primary : Color.secondary)
            }
            Divider()
            Text(m.ready ? "Preferences in use" : "General rules in use").font(.headline)
            Text("We test on the newest quarter of decisions and exclude those launches from training. The model needs 20 test decisions, at least five of each choice, fewer mistakes than both keeping everything and a two-hour rule, and at most one false alarm per ten Keep answers.")
            if let fit = m.fit {
                Text("Correct \(fit.correct)/\(fit.size)   ·   Best rule \(fit.baseline)/\(fit.size)   ·   False alarms \(fit.falsePositives)/\(fit.keeps) Keep")
                    .help("These counts describe past choices. They do not guarantee that closing a session is safe.")
                let names = ["Quiet time","Footprint","Terminal attached","Child count"]
                let factors = fit.weights.dropFirst().enumerated().sorted { abs($0.element) > abs($1.element) }
                Text("Largest fitted weights   ·   " + factors.prefix(2).map { names[$0.offset] + ($0.element > 0 ? " → review" : " → keep") }.joined(separator:"   ·   "))
                    .help("Direction of a learned association on the model’s input scales. It is not a cause or a safety score.")
                if !m.families.isEmpty { Text("Family models   ·   " + m.families.keys.sorted().joined(separator:", ")) }
            } else {
                Text("Waiting for enough data and at least 8 examples of each choice in training. Progress measures data collected, not accuracy.").foregroundStyle(.secondary)
            }
        }.padding(24).frame(width:585).fixedSize(horizontal:false,vertical:true)
    }
}
