import SwiftUI
import PowerWatchCore

extension ProcessCost {
    var totals: String {
        memoryLabel + String(format:"  ·  %.1f%% CPU",cpu)
    }
    var memoryLabel: String {
        tasks.isEmpty ? "—" : (partial ? "≥ " : "") + memory.formatted() + " MiB"
    }
}

struct ResourceBreakdown: View {
    @ObservedObject var model: Monitor
    let group: Session
    let split: CostSplit
    @State private var expanded = false
    @State private var servers = false

    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            DisclosureGroup(isExpanded:$expanded) {
                VStack(alignment:.leading,spacing:10) {
                    if !split.workers.tasks.isEmpty {
                        category("Conversation workers",split.workers,.teal)
                    }
                    if !split.shared.tasks.isEmpty {
                        category("Shared infrastructure",split.shared,.indigo)
                    }
                    if !split.helpers.tasks.isEmpty {
                        category("Unattributed helpers",split.helpers,.orange)
                    }
                    Text("Each PID counts once. A dedicated worker includes its children until another worker takes over. Helpers under a shared worker have no verified chat owner.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }.padding(.vertical,6)
            } label: {
                Text("CPU and memory breakdown").fontWeight(.medium)
            }.help("Expand to see the processes in each total. The colors follow the categories below.")
            GeometryReader { geo in
                let scale = geo.size.width / CGFloat(max(1,group.memory))
                HStack(spacing:0) {
                    Color.teal.frame(width:scale*CGFloat(split.workers.memory))
                    Color.indigo.frame(width:scale*CGFloat(split.shared.memory))
                    Color.orange.frame(width:scale*CGFloat(split.helpers.memory))
                }
            }.frame(height:7).clipShape(Capsule())
                .help("Memory by owner. The same PID contributes to only one color.")
            HStack {
                key("Chats",split.workers,.teal)
                Spacer()
                key("Shared",split.shared,.indigo)
                Spacer()
                key("Helpers",split.helpers,.orange)
            }.font(.caption)
            if !split.servers.isEmpty {
                let count = split.servers.count
                let serversCost = ProcessCost(tasks:split.servers.flatMap(\.cost.tasks))
                Button {
                    servers = true
                } label: {
                    HStack {
                        Text("MCP servers · \(count) \(count == 1 ? "launch" : "launches")")
                        Spacer()
                        Text(serversCost.memoryLabel).monospacedDigit()
                        Image(systemName:"chevron.right")
                    }.contentShape(Rectangle())
                }.buttonStyle(.link)
                    .help("Inspect local tool servers in this group. These processes already contribute to the totals above.")
                    .sheet(isPresented:$servers) { ServerInspector(model:model,scope:group.id) }
            }
        }
    }

    private func key(_ title: String, _ cost: ProcessCost, _ tint: Color) -> some View {
        HStack(spacing:4) {
            Circle().fill(tint).frame(width:7,height:7)
            Text("\(title) \(cost.memoryLabel)")
        }.help("\(cost.tasks.count) processes · \(cost.totals). A dash means no separate cost could be attributed here.")
    }

    private func category(_ title: String, _ cost: ProcessCost, _ tint: Color) -> some View {
        DisclosureGroup {
            ForEach(cost.tasks.sorted { $0.memory > $1.memory }) { p in
                HStack {
                    Text(p.server?.name ?? p.name).lineLimit(1)
                    Text("#\(String(p.pid))").foregroundStyle(.secondary)
                    Spacer()
                    Text(p.valid ? "\(p.memory) MiB" : "—")
                    Text("\(p.measuredCPU,specifier:"%.1f")%").frame(width:54,alignment:.trailing)
                    ProcessActions(model:model,task:p,locked:group.protected)
                }.font(.callout).monospacedDigit()
                    .help("\(p.name) · parent PID \(p.parent). Memory and CPU for this process only. Dashes mean unavailable.")
            }
        } label: {
            HStack {
                Circle().fill(tint).frame(width:7,height:7)
                Text(title)
                Spacer()
                Text(cost.totals).monospacedDigit()
            }.font(.callout)
        }.help("Show individual processes, largest first. Partial totals include measured processes only.")
    }
}

struct ServerInspector: View {
    @ObservedObject var model: Monitor
    let scope: Int64?
    @Environment(\.dismiss) private var dismiss
    @State private var selected: String?
    @State private var inspected: TaskSample?
    @State private var repeated = false
    @State private var copied = ""

    var body: some View {
        let group = model.tracker.groups.first { $0.id == scope }
        let all = scope == nil ? model.tracker.servers : ServerSummary.summarize(group?.costs?.servers ?? [])
        let rows = repeated ? all.filter { $0.repeats > 0 } : all
        let current = rows.first { $0.id == selected } ?? rows.first
        let launches = all.flatMap(\.launches)
        let cost = ProcessCost(tasks:launches.flatMap(\.cost.tasks))
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("MCP servers").font(.title2.bold())
                Text(group.map { "· \($0.root.name) #\(String($0.root.pid))" } ?? (scope == nil ? "· All groups" : "· Group ended"))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                    .help("Return to Processes. No workload or settings will change.")
            }
            Text("MCP servers connect apps to tools. A launcher starts a server. PowerWatch groups the two together so one tool launch can have several process IDs.")
                .fixedSize(horizontal:false,vertical:true)
            HStack {
                Text("\(launches.count) \(launches.count == 1 ? "launch" : "launches")  ·  \(cost.tasks.count) \(cost.tasks.count == 1 ? "PID" : "PIDs")  ·  \(cost.totals)").monospacedDigit().fontWeight(.medium)
                    .help("All detected local servers in this scope. Costs include matching launchers. These totals overlap the process view. Remote services and unrecognized commands are excluded.")
                Spacer()
                Toggle("Repeated tools",isOn:$repeated).toggleStyle(.checkbox)
                    .help("Filter the list to servers with matching launch commands under the same parent. Totals above still cover all detected servers.")
            }
            Divider()
            if let current {
                HStack(alignment:.top,spacing:16) {
                    ScrollView {
                        VStack(spacing:4) {
                            ForEach(rows) { row in
                                Button {
                                    selected = row.id
                                } label: {
                                    VStack(alignment:.leading,spacing:5) {
                                        Text(verbatim:row.id).fontWeight(.medium).lineLimit(2)
                                        HStack {
                                            Text("\(row.launches.count)×")
                                            if row.repeats > 0 { Text("Repeated").foregroundStyle(.orange) }
                                            Spacer()
                                            Text(row.cost.memoryLabel)
                                        }.font(.caption).foregroundStyle(.secondary)
                                    }.padding(10).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                    .background(current.id == row.id ? Color.accentColor.opacity(0.15) : .clear,in:RoundedRectangle(cornerRadius:8))
                                    .help("\(row.id) · \(row.cost.tasks.count) processes · \(row.cost.totals). Select for launch details.")
                            }
                        }
                    }.frame(width:208)
                    Divider()
                    detail(current)
                }
            } else {
                ContentUnavailableView(repeated ? "No repeated launches" : "No local servers detected",systemImage:"magnifyingglass",
                    description:Text("PowerWatch recognizes local MCP launch commands during scheduled checks. Some clients hide server details."))
            }
            Divider()
            HStack {
                Text("Repeated tools can serve different clients. Quit targets one PID.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                if let current {
                    Button(copied == current.id ? "Copied" : "Copy investigation") {
                        NSPasteboard.general.clearContents()
                        copied = NSPasteboard.general.setString(current.investigation,forType:.string) ? current.id : ""
                        if copied.isEmpty { model.error = "Could not write to the clipboard." }
                        DispatchQueue.main.asyncAfter(deadline:.now()+2) { copied = "" }
                    }.help("Copy a read-only request with counts, footprint and PIDs. No names, commands, conversation text or settings are copied.")
                }
            }
        }.padding(22).frame(width:738,height:568)
        .onChange(of:current?.id) { finishInspection() }
        .onDisappear { finishInspection() }
    }

    private func finishInspection() {
        if let inspected { model.feedback(inspected,.inspected) }
        inspected = nil
    }

    private func detail(_ row: ServerSummary) -> some View {
        ScrollView {
            VStack(alignment:.leading,spacing:10) {
                Text(verbatim:row.id).font(.title3.bold())
                Text("\(row.launches.count) \(row.launches.count == 1 ? "launch" : "launches") · \(row.cost.tasks.count) \(row.cost.tasks.count == 1 ? "PID" : "PIDs") · \(row.parents) \(row.parents == 1 ? "parent" : "parents")")
                    .help("Parent PIDs show which processes started these servers. A shared parent can serve many conversations.")
                Text(row.cost.totals).font(.headline).monospacedDigit()
                    .help("The sum of visible processes for this tool, including recognized launchers. CPU is per core. Shared pages may remain in memory.")
                if !row.launcherCost.tasks.isEmpty {
                    Text("Includes \(row.launcherCost.memoryLabel) in \(row.launcherCost.tasks.count) paired \(row.launcherCost.tasks.count == 1 ? "launcher" : "launchers")")
                        .font(.callout).foregroundStyle(.secondary)
                        .help("Some package managers stay open after starting the server. A direct, pinned server executable may avoid a launcher. Verify compatibility first. This is measured memory, not guaranteed savings.")
                }
                Text(row.diagnosis).font(.callout).fixedSize(horizontal:false,vertical:true)
                    .help("PowerWatch compares launch commands in memory. Even identical commands can have different settings, connections or project directories.")
                ForEach(row.launches) { instance in
                    Divider()
                    HStack {
                        Text("\(instance.client) · parent \(String(instance.root.parent))").fontWeight(.medium)
                            .help("Process group and PID that started this instance. Immediate parent · \(instance.host ?? "outside this group").")
                        if row.repeatedIDs.contains(instance.id) {
                            Text("Repeat").font(.caption).foregroundStyle(.orange)
                                .help("This parent started the same command earlier. The oldest launch serves as a reference. It can be just as important as a newer one.")
                        }
                        Spacer()
                        Text(instance.cost.totals).monospacedDigit()
                    }
                    ForEach(instance.cost.tasks.sorted { $0.start < $1.start }) { p in
                        let locked = model.tracker.groups.first { $0.members.contains { $0.id == p.id } }?.protected ?? true
                        HStack {
                            Button {
                                let open = inspected?.id == p.id
                                finishInspection()
                                if !open { inspected = p }
                            } label: {
                                Label("\(p.server?.launcher == true ? "Launcher" : "Server") #\(String(p.pid))",systemImage:inspected?.id == p.id ? "chevron.down" : "chevron.right")
                            }.buttonStyle(.plain)
                                .help("Inspect this PID. With learning on, moving on gives one weak Keep hint unless you made a stronger choice.")
                            Spacer()
                            Text(p.valid ? "\(p.memory) MiB" : "—").foregroundStyle(.secondary)
                            ProcessActions(model:model,task:p,locked:locked)
                        }.font(.callout)
                        if inspected?.id == p.id {
                            Text("\(p.name) · parent \(String(p.parent)) · \(String(format:"%.1f",p.measuredCPU))% CPU · " + (p.quietMinutes.map { $0 == 0 ? "Activity seen" : "\($0) min quiet" } ?? "Activity unknown"))
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    Text(instance.quiet.map { $0 == 0 ? "Activity seen" : "\($0) min quiet" } ?? "Activity unknown")
                        .font(.caption).foregroundStyle(.secondary)
                        .help("The shortest observed quiet time among the launcher and server. Waiting on a live connection can look idle.")
                    if instance.root.start > 0 {
                        Text("Started " + Date(timeIntervalSince1970:Double(instance.root.start)/1e6).formatted(date:.abbreviated,time:.standard))
                            .font(.caption).foregroundStyle(.secondary)
                            .help("Compare launch times across tools. A client may start several tools together when opening a new session.")
                    }
                }
            }.padding(.trailing,8).frame(maxWidth:.infinity,alignment:.leading)
        }.id(row.id)
    }
}
