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
    @State private var showServers = false
    @State private var reviewing = false
    @State private var skipped = Set<Int64>()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var learning: Learning { model.learning }

    private var rows: [Session] {
        model.tracker.groups.filter { g in
            if reviewing { return g.episode != nil && g.decision == nil && !skipped.contains(g.id) }
            let included = filter == "All" || (filter == "Development" && g.developer) ||
                (filter == "Review" && g.candidate) || (filter == "Protected" && g.protected)
            return included && (query.isEmpty || g.chatTooltip.localizedCaseInsensitiveContains(query) || g.members.contains {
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
                    .help("Learn why PowerWatch uses two local models, check their progress or open the GitHub guide.")
                Button(reviewing ? "Finish review" : queue == 0 ? "Nothing to rate" : "Rate \(queue) sessions") {
                    skipped.removeAll()
                    reviewing.toggle()
                    selected = nil
                }.disabled(!reviewing && queue == 0)
                    .help("Review unlabeled idle episodes one at a time. Once PowerWatch learns from both choices, it asks about the hardest decisions first.")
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
                .help("Half comes from 500 idle episodes and half from 100 decisions. A full bar means enough examples for a check. PowerWatch must still show it can predict your choices.")
                .accessibilityElement().accessibilityLabel("Training data collected").accessibilityValue(learning.progress.formatted(.percent))
            HStack {
                Text("\(learning.count) / 500 episodes").help("One continuous quiet stretch counts once, however many times it’s sampled. Only development groups count.")
                Spacer()
                Text("\(learning.labels) / 100 decisions").help("Keep and Would close count equally. Changing an answer replaces it. Unsure contributes no label.")
                Spacer()
                Text(learning.ready ? "Validated preferences" : "General rules in use")
                    .help("PowerWatch uses time and memory rules until it predicts your answers better than simple guesses. Open Learning details for the checks.")
            }.font(.callout).foregroundStyle(.secondary)
        }.padding(13).background(.background,in:RoundedRectangle(cornerRadius:12))
    }

    var body: some View {
        let list = rows
        let group = selected == nil ? list.first : list.first { $0.id == selected }
        return VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("Processes").font(.title2.bold())
                let repeats = model.tracker.servers.filter { $0.repeats > 0 }.count
                Button(repeats == 0 ? "MCP servers" : "MCP servers · \(repeats) repeated \(repeats == 1 ? "tool" : "tools")") { showServers = true }
                    .help("See which local tool servers are running across all groups. Repeated tools have multiple matching launches from a single parent.")
                    .sheet(isPresented:$showServers) { ServerInspector(model:model,scope:nil) }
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
                    TextField("Chat, name or PID",text:$query).textFieldStyle(.roundedBorder).frame(width:180)
                        .help("Search the conversation titles and processes in each group. A PID is the number macOS assigned to a process.")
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
                                            Text(g.root.name).fontWeight(.semibold).lineLimit(1).layoutPriority(1)
                                            if let title = g.chatLabel {
                                                Text(verbatim:title).font(.callout).foregroundStyle(.secondary)
                                                    .lineLimit(1).truncationMode(.tail)
                                            }
                                            Spacer(minLength:4)
                                            Text(g.complete ? "\(g.memory) MiB" : "Partial").monospacedDigit().fixedSize()
                                        }
                                        HStack(spacing:5) {
                                            Circle().fill(g.kind.tint).frame(width:7,height:7)
                                            Text(g.kind.rawValue).lineLimit(1)
                                            if g.chats.count > 1 {
                                                Text("· \(g.chats.count) chats").fixedSize()
                                            }
                                            Spacer()
                                            Text("#\(String(g.root.pid))")
                                        }.font(.caption).foregroundStyle(.secondary)
                                    }.padding(10).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                    .background(group?.id == g.id ? Color.accentColor.opacity(0.15) : .clear,in:RoundedRectangle(cornerRadius:8))
                                    .help((g.chatTooltip.isEmpty ? "" : g.chatTooltip + "\n\n") + "\(g.reason) \(g.members.count) processes. Footprint is an estimate, not guaranteed savings.")
                            }
                        }
                    }.frame(width:248)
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
    @State private var showChats = false
    @State private var copied = ""
    @State private var span = 60
    @State private var points = [HistoryStore.Point]()
    @State private var hover: Int?
    private var end: Int { Int(stamp.timeIntervalSince1970/60) }

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:11) {
                HStack {
                    Text(group.root.name).font(.title3.bold()).lineLimit(1).layoutPriority(1)
                    Text("PID \(String(group.root.pid))").fixedSize().foregroundStyle(.secondary)
                        .help("macOS can reuse an ID. PowerWatch also checks the launch time on every scan.")
                    if let name = group.chatLabel {
                        Text(verbatim:name).lineLimit(1).truncationMode(.tail)
                            .foregroundStyle(.secondary).layoutPriority(-1)
                            .help(group.chatTooltip)
                    }
                    Spacer(minLength:0)
                    Button(group.protected ? "Unprotect" : "Protect", systemImage:group.protected ? "lock.open" : "lock") { model.protect(group) }
                        .disabled(!group.root.valid)
                        .help("Exclude this launch and its tree from review and cleanup until you unprotect it or it exits. Monitoring continues.")
                }
                if !group.chats.isEmpty { conversations }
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
                if let split = group.costs {
                    ResourceBreakdown(model:model,group:group,split:split)
                }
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

    private var conversations: some View {
        let count = group.chats.count
        let label = count == 1 ? "Conversation" : "\(count) conversations · Worker costs"
        return DisclosureGroup(isExpanded:$showChats) {
            VStack(alignment:.leading,spacing:8) {
                if count > 1 {
                    Text("Each worker with a single linked chat gets its own total. When several chats share a worker, PowerWatch keeps that cost together.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                ForEach(group.chats) { chat in
                    Divider()
                    HStack {
                        Text(verbatim:chat.title ?? (model.rules.chatLabels == false ? "Title hidden" : "Title unavailable"))
                            .fontWeight(.medium).fixedSize(horizontal:false,vertical:true)
                        Spacer()
                        Text("PID \(String(chat.pid))").font(.caption).foregroundStyle(.secondary)
                            .help("This process has a matching session record or an open conversation file. One process can host multiple chats.")
                    }
                    if let cost = group.costs?.dedicated[chat.pid] {
                        Text("\(cost.totals)  ·  \(cost.tasks.count) PIDs").font(.callout).monospacedDigit()
                            .help("This worker and its children, excluding other chat workers. This estimate is not a promise of memory savings.")
                    } else {
                        let linked = group.chats.filter { $0.pid == chat.pid }.count
                        Text("Shared worker · \(linked) chats · Per-chat cost unavailable").font(.callout).foregroundStyle(.secondary)
                            .help("This worker handles several chats. The shared cost appears once in the breakdown. No equal split is assumed.")
                    }
                    if model.rules.chatTimes != false {
                        Text(chat.turn.rawValue).font(.callout).foregroundStyle(chat.pending ? Color.blue : .secondary)
                            .help("Last reported turn state. A finished response does not mean the project is done.")
                        HStack {
                            Text("You  " + time(chat.user))
                            Spacer()
                            Text("AI  " + time(chat.assistant))
                        }.font(.callout).monospacedDigit()
                            .help("Last local prompt and assistant text we could identify. Tool events are skipped. A dash means no reliable timestamp was found in recent records.")
                        if model.rules.chatPreviews == true {
                            if let user = chat.userPreview { Text(verbatim:"You · " + user).font(.callout) }
                            if let ai = chat.assistantPreview { Text(verbatim:"AI · " + ai).font(.callout) }
                        }
                    }
                }
            }.padding(.vertical,5)
        } label: {
            HStack {
                Text(label).fontWeight(.medium)
                if count == 1, let chat = group.chats.first, model.rules.chatTimes != false {
                    Text(chat.turn.rawValue).foregroundStyle(.secondary)
                    Spacer()
                    if let latest = chat.latest { Text(time(latest)).foregroundStyle(.secondary) }
                }
            }.font(.callout)
        }.help("Expand for the full titles and available message times. Each open conversation appears once. Some workers have no identifiable chat.")
    }

    private func time(_ date: Date?) -> String {
        date?.formatted(date:.abbreviated,time:.shortened) ?? "—"
    }

    private var decisions: some View {
        VStack(alignment:.leading,spacing:7) {
            if let advice = model.learning.advice(group) {
                Text(advice).font(.callout.bold())
                    .help("Logistic regression uses resource patterns and available conversation activity to estimate your preference. Only your feedback teaches it. A suggestion never authorizes closing work.")
            }
            if let estimate = Learning.returnRate(model.tracker.episodes,group:group) {
                Text("History  ·  \(estimate.rate.formatted(.percent.precision(.fractionLength(0)))) estimated to resume within 2h (\(estimate.count) \(estimate.family ? group.family : "pooled") episodes).")
                    .help("Survival analysis estimates how often similar groups resumed in the next two hours. Pooled means multiple tool families contributed. Disappearing sessions count only while observed. Your feedback does not affect this estimate.")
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
                        Text("\(task.measuredCPU,specifier:"%.1f")%")
                        Text(task.quietMinutes.map { $0 == 0 ? "Busy" : "\($0)m quiet" } ?? "—")
                            .foregroundStyle(.secondary)
                            .help("Quiet time for this PID alone. A dash means there is no comparable previous reading.")
                        Text(task.valid ? "\(task.memory) MiB" : "—").frame(width:80,alignment:.trailing)
                    }.font(.callout).monospacedDigit()
                        .help("Parent PID \(task.parent). \(task.terminal ? "Terminal attached." : "No terminal seen.") State \(task.state) · R running, S sleeping, I idle, T stopped, U blocked, Z exited. CPU uses interval averages when available and the current reading otherwise. Memory is this process’s footprint.")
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
        Section("AI conversations") {
            Toggle("Show chat titles",isOn:Binding(get:{ model.rules.chatLabels != false },set:{ model.rules.chatLabels = $0 }))
                .help("Match live Claude Code sessions and Codex conversation files to processes. Titles stay in memory and can be visible during screen sharing.")
            Toggle("Show turn status and message times",isOn:Binding(get:{ model.rules.chatTimes != false },set:{ model.rules.chatTimes = $0 }))
                .help("Read recent local records. New messages interrupt quiet time. Pending turns stay out of review. If learning is on, single-chat feedback can include numeric activity clues.")
            if model.rules.chatTimes != false {
                Toggle("Show short message previews",isOn:Binding(get:{ model.rules.chatPreviews == true },set:{ model.rules.chatPreviews = $0 }))
                    .help("Off by default. Expanded chats can show up to 160 characters per speaker, including private text. Avoid enabling this while sharing your screen.")
            }
            Text("Titles and snippets stay on this Mac, outside history, reports and copied prompts. Expand a conversation to see its worker cost when available. Changing these options restarts observation at the next check.")
                .foregroundStyle(.secondary)
        }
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
                .help("Learn when quiet groups resume and which ones you prefer to keep. This runs on your Mac without AI reports. Turning it off pauses learning and hides predictions. Saved decisions expire with history.")
            Text("PowerWatch keeps changes and hourly checkpoints for seven days, then hourly summaries for the remaining history window. No session URLs, arguments or process names are saved.").foregroundStyle(.secondary)
            HStack {
                Button("Learning details") { details = true }.help("Learn how the two estimates work, see your progress and open the GitHub guide.")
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
    @State private var checks = false

    var body: some View {
        let m = model.learning
        VStack(alignment:.leading,spacing:14) {
            Text("How PowerWatch learns").font(.title2.bold())
            if !model.rules.learning { Text("Learning paused. Saved answers stay until they expire or you reset learning.") }
            else {
                Text("\(m.count) episodes   ·   \(m.keeps) Keep   ·   \(m.labels-m.keeps) Would close")
                    .help("Each continuous quiet period counts once. Keep and Would close count equally. Unsure adds no vote.")
            }
            Picker("Learning",selection:$checks) {
                Text("How it works").tag(false)
                Text("Progress and checks").tag(true)
            }.labelsHidden().pickerStyle(.segmented)
                .help("See what the two estimates mean or check how well PowerWatch predicts your choices.")
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    if checks { evaluation(m) } else { explanation }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(.trailing,6)
            }.id(checks)
            Divider()
            HStack {
                Link("Read the learning guide on GitHub ↗",destination:URL(string:"https://github.com/kmaurinjones/PowerWatch/blob/main/docs/Learning.md")!)
                    .help("Open examples, the exact checks and links to the Swift source in your browser. The link includes no local data.")
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).help("Return without changing settings.")
            }
        }.padding(24).frame(width:585,height:548)
    }

    @ViewBuilder private var explanation: some View {
        Text("A quiet server might be waiting for your next build. Two models help you decide what deserves a closer look. Each is a calculation that learns from examples on your Mac.")
        Text("Will this group get busy again?").font(.headline)
            .help("A group includes a development tool and the processes it started. Busy children count as activity.")
        Text("PowerWatch looks at other groups that stayed quiet this long. How often did they resume within two hours? If your Mac went to sleep, only the time before sleep counts.")
        Text("Method · Kaplan–Meier survival analysis").foregroundStyle(.secondary)
            .help("Survival means staying quiet here. A session that disappears stops contributing at its last observation. Its disappearance never counts as a vote to close.")
        Divider()
        Text("Would you usually keep it?").font(.headline)
            .help("This learns your preferences from explicit answers. Returning activity and your decision to keep something are different questions.")
        Text("Your “Keep” and “Would close” answers teach PowerWatch to weigh quiet time, memory, whether a terminal is attached and how many child processes the group has. For one linked conversation it can also weigh recent activity, the last speaker and whether the turn finished. It never learns from the words.")
        Text("Method · Logistic regression").foregroundStyle(.secondary)
            .help("Logistic regression combines your feedback and measured clues into a score from zero to one. A high score means the session resembles ones you’d close. It cannot measure the risk of closing it.")
        Text("Neither model sees unsaved work or knows what’s safe to close. PowerWatch never closes your processes.").fontWeight(.medium)
    }

    @ViewBuilder private func evaluation(_ m: Learning) -> some View {
        Text("One uninterrupted quiet stretch counts once. Examples expire with history.").help("Sleep, gaps between checks and changes to the group interrupt a stretch.")
        Divider()
        ForEach(Array(["Observing · Conservative rules from the first check.",
            "Recognizing patterns · 50 episodes. Show estimates when enough match.",
            "Learning your habits · 200 episodes and 50 decisions across both choices.",
            "Personalized · 500 episodes, 100 decisions and a passing test.",
            "Fine-tuned · 2,000 episodes, 300 decisions and a separate passing test for a tool family with 100 decisions."].enumerated()),id:\.offset) { index, text in
            Label(text,systemImage:index < m.level ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(index < m.level ? Color.primary : Color.secondary)
        }
        Divider()
        Text(m.ready ? "Preferences in use" : "General rules in use").font(.headline)
        Text("PowerWatch tests its guesses on the newest quarter of your answers. It must beat two simple rules and rarely suggest closing something you’d keep.").help("The test uses separate launches that the model never trained on. At least 20 test answers, including five of each kind. The rules are always Keep and Would close after two quiet hours. At most one false alarm per ten Keep answers.")
        if let fit = m.fit {
            Text("Correct \(fit.correct)/\(fit.size)   ·   Best rule \(fit.baseline)/\(fit.size)   ·   False alarms \(fit.falsePositives)/\(fit.keeps) Keep")
                .help("Correct shows how often the model matched you. Best rule shows how often the better simple rule matched you. A false alarm means the model guessed Would close when you chose Keep.")
            let names = Array(PreferenceFit.inputs.dropFirst())
            let factors = fit.weights.dropFirst().enumerated().filter { abs($0.element) > 0.0001 }.sorted { abs($0.element) > abs($1.element) }
            Text("Learned patterns   ·   " + factors.prefix(2).map { names[$0.offset] + ($0.element > 0 ? " → review" : " → keep") }.joined(separator:"   ·   "))
                .help("The arrows show how these inputs shift the model’s guess, with the others held constant. They cannot tell you why you made a choice.")
            if !m.families.isEmpty { Text("Family models   ·   " + m.families.keys.sorted().joined(separator:", ")) }
        } else {
            Text("Learning needs at least eight of each answer after setting aside the test launches. More examples can help, but a full bar never guarantees accuracy.").foregroundStyle(.secondary)
        }
    }
}
