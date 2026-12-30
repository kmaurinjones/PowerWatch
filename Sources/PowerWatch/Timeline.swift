import SwiftUI
import PowerWatchCore

private let sea = Color(red: 0.35, green: 0.91, blue: 0.76)
private let sky = Color(red: 0.44, green: 0.76, blue: 1)
private let sun = Color(red: 1, green: 0.78, blue: 0.4)

enum Source: String, CaseIterable {
    case all = "All", ac = "Plugged in", battery = "Battery"
    func matches(_ row: Sample) -> Bool { self == .all || row.ac == (self == .ac) }
}

struct Timeline: View {
    @ObservedObject var model: Monitor
    @Binding var source: Source
    @State private var span = 30
    @State private var frozenEnd: Int?
    @State private var focus: Int?
    @State private var pinned = false
    @State private var rows = [Sample]()

    var body: some View {
        let now = Int(model.updated.timeIntervalSince1970 / 60)
        let eligible = model.stats.filter { source == .all || $0.key == (source == .ac) }.values
        let latest = eligible.map(\.last).max() ?? now
        let end = frozenEnd ?? now
        let start = end - span
        let query = HistoryWindow(end: end, span: span, ac: source == .all ? nil : source == .ac, revision: model.revision)
        let grouped = query.bucket > 1
        let cpuMode = !rows.contains { $0.watts != nil }
        let points = rows.filter { cpuMode ? $0.cpu != nil : $0.watts != nil }
        let values = points.compactMap { cpuMode ? $0.cpu : $0.watts }
        let peak = values.indices.max { values[$0] < values[$1] }
        let selected = focus.flatMap { minute -> Sample? in
            let candidates = grouped ? points.filter { $0.bucketStart <= minute && minute < $0.bucketStart + query.bucket } : points
            guard let row = candidates.min(by: { abs($0.plotMinute - minute) < abs($1.plotMinute - minute) }),
                  grouped || abs(row.minute - minute) <= row.interval/2 else { return nil }
            return row
        }
        let inspect = focus == nil ? peak.map { points[$0] } : selected
        let goal = source == .battery && !cpuMode ? model.display.last?.budget : nil
        let tint = (selected?.ac ?? points.last?.ac ?? (source == .ac)) ? sky : sea
        let unit = cpuMode ? "%" : " W"
        let avg = rows.mean(cpu: cpuMode)
        VStack(spacing: 14) {
            HStack {
                Picker("Power source", selection: $source) {
                    ForEach(Source.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 267)
                .help("Select history only. Alerts follow the actual power source.")
                Spacer()
                RangePicker(span: $span)
                Button { frozenEnd = end - span } label: { Image(systemName: "chevron.left") }
                    .help("Previous time window").disabled(!eligible.contains { $0.first <= start })
                Button { frozenEnd = end + span < now ? end + span : nil } label: { Image(systemName: "chevron.right") }
                    .help("Next time window").disabled(frozenEnd == nil)
                SnapshotButton(model: model)
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: source == .battery ? "battery.75percent" : source == .ac ? "powerplug.fill" : "waveform.path.ecg")
                        .foregroundStyle(tint)
                    Text(cpuMode && !values.isEmpty ? "CPU load" : source == .ac ? "System power" : source == .battery ? "Battery draw" : "Power by source")
                        .font(.system(size: 16, weight: .semibold))
                    Spacer()
                    let first = Date(timeIntervalSince1970: Double(start * 60))
                    let last = Date(timeIntervalSince1970: Double(end * 60))
                    Text(first.formatted(.dateTime.month(.abbreviated).day().hour().minute()) + " – " +
                        last.formatted(Calendar.current.isDate(first, inSameDayAs: last) ? .dateTime.hour().minute() : .dateTime.month(.abbreviated).day().hour().minute()))
                    Text("·  " + query.resolution).help("Each point averages available readings for one source. Gaps stay empty. The sampling schedule is unchanged.")
                }.font(.callout).foregroundStyle(.white.opacity(0.82))
                if points.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "chart.xyaxis.line").font(.title)
                        Text("No readings in this range").font(.headline)
                        if eligible.isEmpty {
                            Text("Leave PowerWatch running on this power source to begin.")
                        } else {
                            Button("Show last recorded window") { frozenEnd = latest }
                        }
                    }.frame(maxWidth: .infinity).frame(height: 259)
                } else {
                    HStack(alignment: .top) {
                        metric(selected != nil ? "Selected" : grouped ? "Latest average" : frozenEnd != nil || now - latest > model.prefs.interval ? "Last recorded" : "Latest", cpuMode ? (selected ?? rows.last)?.cpu : (selected ?? rows.last)?.watts, unit, tint)
                        Spacer()
                        metric(span == 30 ? "30 min avg" : "Average", avg, unit, .white)
                        Spacer()
                        metric(grouped ? "Peak average" : "Peak", values.max(), unit, .white)
                        Spacer()
                        if let goal {
                            metric("\(model.prefs.hours) h budget", goal, unit, sun)
                        } else {

                            metric(cpuMode ? "Peak swap" : "Mean CPU", cpuMode ? rows.compactMap(\.swap).max().map { Double($0)/1024 } : rows.mean(cpu: true), cpuMode ? " GiB" : "%", sun)
                        }
                    }
                    PowerPlot(rows: points, values: values, start: start, end: end, goal: goal, highlight: inspect,
                              cpu: cpuMode, focus: $focus, pinned: $pinned)
                        .frame(height: 211)
                        .accessibilityLabel("Average \(avg ?? 0)\(unit). Peak \(values.max() ?? 0)\(unit).")
                    HStack(spacing: 16) {
                        if source != .ac { legend("Battery", sea) }
                        if source != .battery { legend("Plugged in", sky) }
                        if goal != nil { legend("Goal", sun) }
                        if !cpuMode && points.contains(where: { $0.average5 != nil }) { legend("5 min average", .white) }
                        Spacer()
                        Text(pinned ? "Click to release" : "Hover to inspect  ·  Click to pin")
                    }.font(.caption).foregroundStyle(.white.opacity(0.79))
                }
                Divider().overlay(.white.opacity(0.15))
                if let row = inspect {
                    HStack(spacing: 12) {
                        Text(grouped ? (selected == nil ? "Peak average" : "Average") : (selected == nil ? "Peak" : "Sample")).foregroundStyle(row.ac ? sky : sea).fontWeight(.semibold)
                        Text(grouped ? row.rangeLabel : row.date.formatted(.dateTime.hour().minute()))
                        if source == .all { Text(row.ac ? "Plugged in" : "Battery").foregroundStyle(row.ac ? sky : sea) }
                        if let cpu = row.cpu { Text("CPU \(cpu, specifier: "%.0f")%") }
                        if let tests = row.tests { Text("\(tests) test \(tests == 1 ? "run" : "runs")") }
                        if let servers = row.servers { Text("\(servers) Postgres") }
                        if row.cpu == nil && row.tests == nil { Text("Power only").foregroundStyle(.white.opacity(0.68)) }
                        Spacer()
                        if row.excluded { Text("Override") }
                        if let value = cpuMode ? row.cpu : row.watts { Text("\(value, specifier: "%.1f")\(unit)").bold() }
                    }.font(.callout).lineLimit(1)
                    .help(grouped ? "Averages for this source only. Test and server counts are rounded." : "Workloads seen during this sample are possible contributors. \(row.families)")
                } else {
                    Text("No reading here. Gaps are never filled with estimates.").font(.callout).foregroundStyle(.white.opacity(0.75))
                }
            }
            .padding(.horizontal, 23).padding(.vertical, 19).foregroundStyle(.white)
            .background(Color(red: 0.047, green: 0.112, blue: 0.15), in: RoundedRectangle(cornerRadius: 18))
            .monospacedDigit()
            HStack(spacing: 10) {
                Image(systemName: "lightbulb").foregroundStyle(.secondary)
                if let avg, let goal, goal > 0 {
                    Text("Average draw was \(avg / goal, specifier: "%.1f")× your current \(model.prefs.hours)-hour budget.")
                } else if source == .ac {
                    Text(cpuMode ? "System watts unavailable. CPU is shown when recorded." : "Mac power excludes battery charging. The adapter can draw more.")
                } else {
                    Text(grouped ? "Each color averages one power source separately. Peak shows the highest interval average." : "Gaps have no readings. Each color identifies the power source.")
                }
                Spacer()
                if frozenEnd != nil { Button("Back to now") { frozenEnd = nil } }
            }.font(.callout).foregroundStyle(.secondary)
        }
        .onChange(of: query, initial: true) { _, selection in
            if frozenEnd == nil && selection.bucket == 1 {
                rows = model.display.filter { $0.minute > start && source.matches($0) }
            } else {
                rows = model.rows(selection)
            }
        }
        .onChange(of: span) { _, _ in frozenEnd = nil; focus = nil; pinned = false }
        .onChange(of: frozenEnd) { _, _ in focus = nil; pinned = false }
        .onChange(of: source) { _, _ in focus = nil; pinned = false }
    }

    private func metric(_ title: String, _ value: Double?, _ suffix: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.callout).foregroundStyle(.white.opacity(0.74))
            Text(value.map { String(format: "%.1f", $0) + suffix } ?? "—")
                .font(.system(size: 26, weight: .semibold, design: .rounded)).foregroundStyle(color)
        }
    }

    private func legend(_ label: String, _ tint: Color) -> some View {
        HStack(spacing: 5) {
            Capsule().fill(tint).frame(width: 14, height: 3)
            Text(label)
        }
    }

}

struct RangePicker: View {
    @Binding var span: Int

    var body: some View {
        Picker("Range", selection: $span) {
            Text("30m").tag(30); Text("1h").tag(60); Text("24h").tag(1440)
            Text("7d").tag(10080); Text("30d").tag(43200)
        }.labelsHidden().pickerStyle(.segmented).frame(width: 276)
        .help("Rolling time ending now. Larger windows use 15-minute, hourly or four-hour averages.")
    }
}

struct SnapshotButton: View {
    @ObservedObject var model: Monitor
    @State private var copied = false

    var body: some View {
        Button { saveSnapshot() } label: { Image(systemName: copied ? "checkmark" : "camera") }
            .help("Copy a screenshot of the current window. Review its contents before sharing.")
    }

    private func saveSnapshot() {
        guard let view = window.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            model.error = "Cannot capture the active window."; return
        }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { model.error = "Cannot encode screenshot."; return }
        let board = NSPasteboard.general
        board.clearContents()
        if !board.setData(data, forType: .png) { model.error = "Could not copy the screenshot."; return }
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
    }
}

extension Sample {
    var rangeLabel: String {
        let first = Date(timeIntervalSince1970: Double(bucketStart * 60))
        return first.formatted(.dateTime.hour().minute()) + "–" + first.addingTimeInterval(Double(interval*60)).formatted(.dateTime.hour().minute())
    }
}

private struct PowerPlot: View {
    let rows: [Sample]
    let values: [Double]
    let start: Int, end: Int
    let goal: Double?
    let highlight: Sample?
    let cpu: Bool
    @Binding var focus: Int?
    @Binding var pinned: Bool

    var body: some View {
        GeometryReader { geometry in
            Canvas { context, size in
                let width = size.width - 51
                let floorY: CGFloat = 135
                let high = cpu ? 0 : rows.compactMap(\.average5).max() ?? 0
                let ceiling = max(4, ceil(max(values.max() ?? 0, goal ?? 0, high) / 4) * 4)
                func x(_ minute: Int) -> CGFloat { CGFloat(minute - start) / CGFloat(end - start) * width + 7 }
                func y(_ value: Double) -> CGFloat { floorY - CGFloat(value / ceiling) * 124 }
                func stroke(_ a: CGPoint, _ b: CGPoint, _ color: Color, _ thickness: CGFloat, dashed: Bool = false) {
                    var p = Path()
                    p.move(to: a); p.addLine(to: b)
                    context.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: thickness, dash: dashed ? [5,4] : []))
                }
                func label(_ text: String, at position: CGPoint, anchor: UnitPoint = .center) {
                    context.draw(Text(text).font(.system(size: 11).monospacedDigit()).foregroundColor(.white.opacity(0.68)),
                                 at: position, anchor: anchor)
                }
                for tick in 0...4 {
                    let v = Double(tick) * ceiling / 4
                    stroke(CGPoint(x: 7, y: y(v)), CGPoint(x: width+7,y: y(v)), .white.opacity(0.12), 1)
                    label(String(format: "%.0f", v) + (cpu ? "%" : " W"), at: CGPoint(x: size.width, y: y(v)), anchor: .trailing)
                    let minute = start + (end - start) * tick / 4
                    let date = Date(timeIntervalSince1970: Double(minute * 60))
                    if tick == 0 || tick == 4 || end-start >= 4 {
                        label(date.formatted(end-start > 1440 ? .dateTime.month(.abbreviated).day() : .dateTime.hour().minute()),
                              at: CGPoint(x: x(minute), y: 198), anchor: tick == 0 ? .leading : tick == 4 ? .trailing : .center)
                    }
                }
                if let goal {
                    stroke(CGPoint(x: 7, y: y(goal)), CGPoint(x: 7+width, y: y(goal)), sun, 1.4, dashed: true)
                }
                var previousAverage: CGPoint?
                let pixelWidth = width / CGFloat(end-start)
                var prior: Int?
                for i in rows.indices {
                    let row = rows[i]
                    let point = CGPoint(x: x(row.plotMinute), y: y(values[i]))
                    let tint = row.ac ? sky : sea
                    let bar = max(1, pixelWidth * CGFloat(row.plotWidth))
                    let left = max(7,point.x - bar/2)
                    let length = max(1,min(width+7,point.x+bar/2)-left)
                    context.fill(Path(CGRect(x:left,y:147,width:length,height:5)),with:.color(tint.opacity(0.88)))
                    if let count = row.tests {
                        context.fill(Path(CGRect(x:left,y:158,width:length,height:16)),with:.color(.white.opacity(0.055)))
                        let height = min(CGFloat(count) * 3.2,16)
                        context.fill(Path(CGRect(x:left+0.5,y:174-height,width:max(1,length-1),height:height)),with:.color(.white.opacity(0.6)))
                    }
                    if let j = prior, row.ac == rows[j].ac,
                       row.bucketStart - rows[j].bucketStart <= row.interval {
                        let a = CGPoint(x:x(rows[j].plotMinute),y:y(values[j]))
                        var area = Path()
                        area.move(to:a); area.addLine(to:point)
                        area.addLine(to:CGPoint(x:point.x,y:floorY)); area.addLine(to:CGPoint(x:a.x,y:floorY))
                        area.closeSubpath()
                        context.fill(area, with: .linearGradient(Gradient(colors:[tint.opacity(0.33),tint.opacity(0.035)]),
                            startPoint: CGPoint(x:0,y:10),endPoint:CGPoint(x:0,y:floorY)))
                        stroke(a,point,tint,2.3)
                    }
                    let radius: CGFloat = rows.count > 100 ? 1 : 2.5
                    context.fill(Path(ellipseIn: CGRect(x: point.x-radius, y:point.y-radius,width:radius*2,height:radius*2)),with:.color(tint))
                    if !cpu, let average = row.average5 {
                        let avg = CGPoint(x: point.x, y: y(average))
                        if let previousAverage, i > 0, row.minute == rows[i-1].minute+1 {
                            stroke(previousAverage, avg, .white.opacity(0.9), 1.7)
                        }
                        previousAverage = avg
                    } else { previousAverage = nil }
                    prior = i
                }
                label("Source", at: CGPoint(x:size.width,y:149),anchor:.trailing)
                if rows.contains(where: { $0.tests != nil }) { label("Tests", at: CGPoint(x:size.width,y:166),anchor:.trailing) }
                if let highlight, let i = rows.firstIndex(where: { $0.minute == highlight.minute }) {
                    let p = CGPoint(x:x(highlight.plotMinute),y:y(values[i]))
                    stroke(CGPoint(x:p.x,y:p.y),CGPoint(x:p.x,y:175),.white.opacity(0.45),1,dashed:true)
                    context.fill(Path(ellipseIn: CGRect(x:p.x-5,y:p.y-5,width:10,height:10)),with:.color(.white))
                    context.fill(Path(ellipseIn: CGRect(x:p.x-3,y:p.y-3,width:6,height:6)),with:.color(highlight.ac ? sky : sea))
                }
            }
            .overlay(alignment: .topLeading) {
                if let focus {
                    let px = CGFloat(focus-start) / CGFloat(end-start) * (geometry.size.width-51) + 7
                    tip(focus)
                        .frame(width: 220, alignment: .leading)
                        .padding(12)
                        .background(Color(red: 0.09, green: 0.17, blue: 0.22), in: RoundedRectangle(cornerRadius: 11))
                        .overlay(RoundedRectangle(cornerRadius: 11).stroke(.white.opacity(0.22)))
                        .shadow(color: .black.opacity(0.32), radius: 8, y: 4)
                        .offset(x: px > geometry.size.width/2 ? max(0, px-261) : min(px+17,geometry.size.width-245), y: 6)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                guard !pinned else { return }
                switch phase {
                case .active(let p): focus = min(end, max(start, start + Int(((p.x-7) / (geometry.size.width-51) * CGFloat(end-start)).rounded())))
                case .ended: focus = nil
                }
            }
            .onTapGesture { point in
                pinned.toggle()
                focus = pinned ? min(end, max(start, start + Int(((point.x-7) / (geometry.size.width-51) * CGFloat(end-start)).rounded()))) : nil
            }
        }
    }

    private func tip(_ minute: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            let date = highlight.map { Date(timeIntervalSince1970: Double($0.bucketStart*60)) } ?? Date(timeIntervalSince1970: Double(minute * 60))
            Text(date.formatted(end-start > 60 && highlight != nil ? .dateTime.weekday(.abbreviated).month(.abbreviated).day() : .dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()))
                .foregroundStyle(.white.opacity(0.74))
            if let row = highlight, let i = rows.firstIndex(where: { $0.minute == row.minute }) {
                Text("\(row.ac ? "Plugged in" : "Battery")   \(values[i], specifier: "%.1f")\(cpu ? "% CPU" : " W")")
                    .font(.headline).foregroundStyle(row.ac ? sky : sea)
                if row.interval > 5 { Text("\(row.rangeLabel) · \(cpu ? row.cpuCount : row.powerCount) \((cpu ? row.cpuCount : row.powerCount) == 1 ? "reading" : "readings")") }
                if !cpu, let average = row.average5 {
                    Text("5 min average   \(average, specifier: "%.1f") W")
                }
                if let goal, goal > 0 {
                    Text("\(values[i]/goal, specifier: "%.1f")× budget   ·   \(abs(values[i]-goal), specifier: "%.1f") W \(values[i] > goal ? "over" : "under")")
                        .foregroundStyle(sun)
                }
                if let level = row.charge { Text("\(row.interval > 5 ? "Mean charge" : "Battery at") \(level)%") }
                if let usage = row.cpu {
                    let pressure = [1:"normal", 2:"elevated", 4:"critical"][row.pressure] ?? "unknown"
                    Text("CPU \(usage, specifier: "%.0f")%   ·   \(row.interval > 5 ? "Peak pressure" : "Memory") \(pressure)")
                    if let tests = row.tests, let servers = row.servers {
                        Text("\(tests) Python \(tests == 1 ? "run" : "runs")   ·   \(servers) Postgres")
                    }
                } else { Text("No workload data here.") }
                if !row.alert.isEmpty { Text(row.alert).foregroundStyle(sun) }
            } else {
                Text("No sample for this source.").fontWeight(.semibold)
            }
        }.font(.callout).foregroundStyle(.white)
    }
}

struct Patterns: View {
    @ObservedObject var model: Monitor
    @State private var selected: Int?
    @State private var filter = Source.all

    var body: some View {
        let rows = model.samples.filter { filter.matches($0) }
        let today = Calendar.current.startOfDay(for: model.updated)
        let hours = Dictionary(grouping: rows.filter { $0.watts != nil }) { row in
            let date = row.date
            let day = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: date), to: today).day ?? 0
            return (29-day)*24 + Calendar.current.component(.hour, from: date)
        }
        let alerts = model.samples.lazy.filter { !$0.alert.isEmpty }.reversed().prefix(15)
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Hourly power").font(.title2.weight(.semibold))
                Spacer()
                Picker("Power source", selection: $filter) {
                    ForEach(Source.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 265)
            }
            Text("Last 30 days  ·  Darker cells mean higher average watts. Empty cells have no readings.")
                .foregroundStyle(.secondary)
            GeometryReader { g in
                let w = g.size.width / 24
                let h = g.size.height / 30
                Canvas { context, _ in
                    for i in 0..<720 {
                        let values = hours[i]?.compactMap(\.watts) ?? []
                        let strength = values.isEmpty ? 0 : min(1, values.reduce(0,+)/Double(values.count)/60)
                        let cell = CGRect(x: CGFloat(i%24)*w, y: CGFloat(i/24)*h, width:w-2,height:h-1.5)
                        context.fill(Path(roundedRect:cell,cornerRadius:2),with: .color(values.isEmpty ? .secondary.opacity(0.10) : Color.teal.opacity(0.3 + 0.7*strength)))
                        if i == selected { context.stroke(Path(roundedRect:cell,cornerRadius:2),with:.color(.primary)) }
                    }
                }.onContinuousHover { phase in
                    if case let .active(point) = phase { selected = Int(point.y/h)*24 + Int(point.x/w) }
                    else { selected = nil }
                }
            }.frame(height: 228)
            HStack {
                Text("00:00"); Spacer(); Text("06:00"); Spacer(); Text("12:00"); Spacer(); Text("18:00"); Spacer(); Text("23:00")
            }.monospacedDigit().foregroundStyle(.secondary)
            if let group = hours[selected ?? hours.keys.max() ?? -1], let first = group.first {
                let vals = group.compactMap(\.watts)
                Text("\(first.date.formatted(.dateTime.month(.abbreviated).day().hour()))    ·    \(vals.count) readings    ·    \(vals.reduce(0,+)/Double(vals.count),specifier: "%.1f") W average")
            } else { Text("No samples for this hour. Today is the bottom row.").foregroundStyle(.secondary) }
            Divider()
            if let f = Forecast(model.reading,history:model.samples) {
                Text("If you unplug now   \(f.low)–\(f.high) min").font(.headline)
                Text("Estimate from \(f.sessions) battery sessions with similar CPU use, test runs and Postgres counts.").foregroundStyle(.secondary)
            } else {
                Text("Unplug forecast").font(.headline)
                Text("Available on AC after three similar battery sessions with five matching samples each.").foregroundStyle(.secondary)
            }
            Divider()
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Recent alerts").font(.headline)
                    if alerts.isEmpty { Text("No recorded alerts").foregroundStyle(.secondary) }
                    ForEach(Array(alerts.prefix(4)), id: \.minute) { item in
                        Text("\(item.date.formatted(.dateTime.month(.abbreviated).day().hour().minute()))   \(item.alert)")
                    }
                }
                Spacer()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Monitor events").font(.headline)
                    ForEach(Array(model.events.prefix(4).enumerated()), id: \.offset) { _, event in
                        let stamp = Date(timeIntervalSince1970: Double(event.0 * 60))
                        Text("\(stamp.formatted(.dateTime.month(.abbreviated).day().hour().minute()))   \(event.1)")
                    }
                }
            }.font(.callout)
            Spacer(minLength: 0)
        }
    }
}
