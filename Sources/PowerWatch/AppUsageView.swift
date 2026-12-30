import SwiftUI
import PowerWatchCore

struct AppUsageView: View {
    @ObservedObject var model: Monitor
    @State private var span = 30
    @State private var rows = [Sample]()
    @State private var cursor: Int?

    var body: some View {
        let end = Int(model.updated.timeIntervalSince1970 / 60)
        let query = HistoryWindow(end: end, span: span, revision: model.revision)
        let energy = rows.compactMap { $0.overhead?.batteryMWh }
        let stamp: Date.FormatStyle = span > 1440 ? .dateTime.month(.abbreviated).day() : .dateTime.hour().minute()
        let selected = cursor.flatMap { minute in
            rows.filter { row in
                query.bucket == 1 ? abs(row.minute - minute) <= row.interval/2 :
                    row.bucketStart <= minute && minute < row.bucketStart + query.bucket
            }.min { abs($0.plotMinute - minute) < abs($1.plotMinute - minute) }
        } ?? (cursor == nil ? rows.last : nil)
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("PowerWatch’s own usage").font(.title2.weight(.semibold))
                Spacer()
                RangePicker(span: $span)
                SnapshotButton(model: model)
            }
            Text("Recorded with each scheduled check. Hover over any strip to compare all readings at that time.")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(query.resolution)
                    Spacer()
                    if let selected {
                        Text((cursor == nil ? "Last recorded   " : "") + (query.bucket == 1 ? selected.date.formatted(.dateTime.month(.abbreviated).day().hour().minute()) : selected.date.formatted(.dateTime.month(.abbreviated).day()) + "  " + selected.rangeLabel) + (selected.ac ? "   ·   Plugged in" : "   ·   Battery"))
                    } else { Text("No reading here") }
                }.font(.callout)
                Divider()
                strip("CPU", "100% uses one CPU core. This is PowerWatch’s average since the previous check.", .mint, selected, query, { $0.cpu }, { String(format: "%.2f%%", $0) })
                strip("Helper CPU", "CPU for child processes that finished between checks, including process listings and any optional AI tools.", .cyan, selected, query, { $0.helpers }, { String(format: "%.2f%%", $0) })
                strip("Memory", "Memory macOS attributes to PowerWatch, including compressed pages.", .orange, selected, query, { Double($0.memory) }, bytes)
                strip("Disk I/O", "Bytes macOS attributes to PowerWatch’s disk reads and writes, added up for the interval.", .yellow, selected, query, { app in
                    guard let read = app.read, let written = app.written else { return nil }
                    return Double(read + written)
                }, bytes)
                strip("Database", "Size of local history, including SQLite’s temporary files, measured before saving the reading.", .cyan, selected, query, { $0.disk.map(Double.init) }, bytes)
                strip("CPU power", "Average CPU energy per second in milliwatts, estimated from the Mac’s process energy counter. A dash means unavailable.", .mint, selected, query, { $0.milliwatts }, { String(format: "%.2f mW", $0) })
                HStack {
                    Spacer().frame(width: 96)
                    Text(Date(timeIntervalSince1970: Double((end-span)*60)).formatted(stamp))
                    Spacer()
                    Text("Now")
                    Spacer().frame(width: 102)
                }.font(.caption).foregroundStyle(.white.opacity(0.8))
            }
            .padding(20).monospacedDigit().foregroundStyle(.white)
            .background(Color(red: 0.047, green: 0.112, blue: 0.15), in: RoundedRectangle(cornerRadius: 18))
            HStack {
                Label("CPU energy on battery", systemImage: "battery.75percent").font(.headline)
                Spacer()
                if energy.isEmpty {
                    Text("No measured battery intervals").foregroundStyle(.secondary)
                } else {
                    let mWh = energy.reduce(0,+)
                    Text("\(mWh, specifier: "%.3f") mWh")
                    if let wh = model.reading.fullWh, wh > 0 {
                        Text("≈ \(mWh / (10 * wh), specifier: "%.4f")% of a full charge")
                    }
                }
            }.help("Sum of measured CPU energy for intervals that started and ended on battery. Percentage uses the current battery capacity estimate.")
            Text("CPU energy is an estimate for PowerWatch alone. It excludes helpers, graphics and the display. Rates need two checks while awake. Gaps and unsupported counters stay blank.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .onChange(of: query, initial: true) { _, new in cursor = nil; rows = model.rows(new).filter { $0.overhead != nil } }
    }

    private func bytes(_ value: Double) -> String {
        value == 0 ? "0 B" : ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .file)
    }

    private func strip(_ name: String, _ help: String, _ color: Color, _ selected: Sample?, _ query: HistoryWindow,
                       _ measure: @escaping (AppUsage) -> Double?, _ format: (Double) -> String) -> some View {
        let start = query.end - span
        let values = rows.map { $0.overhead.flatMap(measure) }
        let peak = values.compactMap { $0 }.max() ?? 0
        return HStack {
            Text(name).frame(width: 96, alignment: .leading)
            Canvas { context, size in
                let step = size.width / CGFloat(span)
                for i in rows.indices {
                    let row = rows[i]
                    guard let value = values[i] else { continue }
                    let x = (CGFloat(row.plotMinute - start) - 0.5) * step
                    let h = peak > 0 ? max(2, size.height * value/peak) : 2
                    let width = max(1, min(12, step * CGFloat(row.plotWidth) * 0.72))
                    let rect = CGRect(x: min(x-width/2, size.width-width), y: size.height-h, width: width, height: h)
                    context.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(selected?.minute == row.minute ? .white : color))
                }
            }
            .frame(height: 40).background(.white.opacity(0.045))
            .contentShape(Rectangle())
            .overlay {
                GeometryReader { geometry in
                    Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                        if case .active(let point) = phase {
                            cursor = start + Int((point.x / geometry.size.width * CGFloat(span)).rounded(.up))
                        } else { cursor = nil }
                    }
                }
            }
            Text(selected?.overhead.flatMap(measure).map(format) ?? "—")
                .frame(width: 102, alignment: .trailing).foregroundStyle(color).fontWeight(.medium)
        }.help(help + " Bars scale independently from zero to the highest value in this strip.")
    }
}
