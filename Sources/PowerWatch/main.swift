import AppKit
import SwiftUI
import Sparkle
import PowerWatchCore

final class Chart: NSView {
    var trend: Trend?
    var header: Reading?
    override var isFlipped: Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.owner === self { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with event: NSEvent) {
        guard let t = trend else { return }
        let p = convert(event.locationInWindow, from: nil)
        let inset: CGFloat = header == nil ? 0 : 12
        let fraction = (p.x-inset) / (bounds.width-2*inset)
        let i = min(29,max(0, Int(fraction*30)))
        if p.y > (header == nil ? 69 : 100) {
            if fraction < 0.33 { toolTip = t.interval == 1 ? "Average of five consecutive one-minute readings on this power source. Missing readings break the line." : "One check every five minutes. A five-minute average needs one-minute checks." }
            else if fraction < 0.72 { toolTip = "Median for this source over seven days. Needs 60 readings, about \(t.interval == 1 ? "60 minutes" : "5 hours") on this source. Overrides are excluded." }
            else { toolTip = t.ac ? "Minutes with measured AC system draw in the last 30 minutes." : "Average watts available to last \(t.hours) hours on a full charge." }
        } else {
            let time = Date(timeIntervalSince1970: Double((t.end - 29 + i) * 60))
            let when = time.formatted(date: .omitted, time: .shortened)
            let draw = t.recent[i].map { String(format: "%.1f W", $0) } ?? "No sample"
            let avg = t.averages[i].map { String(format: "  ·  5 min average %.1f W", $0) } ?? ""
            toolTip = "\(when)  ·  \(t.ac ? "Plugged in" : "Battery")  ·  \(draw)\(avg)"
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let t = trend else { return }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let ink = dark ? NSColor.white : NSColor.black
        let soft = ink.withAlphaComponent(dark ? 0.73 : 0.68)
        let line = dark ? mint : NSColor(srgbRed: 0.0, green: 0.40, blue: 0.34, alpha: 1)
        let goal = dark ? amber : NSColor(srgbRed: 0.66, green: 0.33, blue: 0, alpha: 1)
        let inset: CGFloat = header == nil ? 0 : 12
        let width = bounds.width - inset * 2
        let y: CGFloat = header == nil ? 0 : 31
        func text(_ s: String, _ x: CGFloat, _ top: CGFloat, _ size: CGFloat, _ color: NSColor, _ weight: NSFont.Weight = .medium) {
            s.draw(at: NSPoint(x: inset + x, y: top), withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color])
        }
        if let header {
            text(header.usage, 0, 4, 16, ink, .semibold)
            text(header.comparison, width - 74, 6, 13, soft)
        }
        let maxW = max(1, t.recent.compactMap { $0 }.max() ?? 0, t.averages.compactMap { $0 }.max() ?? 0, t.target ?? 0)
        let step = width / 30
        let base = y + 50
        func point(_ i: Int, _ w: Double) -> NSPoint {
            NSPoint(x: inset + (CGFloat(i) + 0.5) * step, y: base - 46 * w / maxW)
        }
        for (i, w) in t.recent.enumerated() {
            guard let w else { continue }
            let p = point(i, w)
            (i == 29 ? ink.withAlphaComponent(0.76) : ink.withAlphaComponent(0.22)).setFill()
            NSBezierPath(roundedRect: NSRect(x: p.x - 3, y: p.y, width: 6, height: max(1, base - p.y)), xRadius: 2, yRadius: 2).fill()
        }
        let empty = !t.recent.contains(where: { $0 != nil })
        if empty {
            text(t.ac ? "AC watts unavailable" : "Waiting for battery readings", 1, y + 17, 12, soft)
        }
        if !empty, let target = t.target {
            let dash = NSBezierPath()
            dash.move(to: point(0, target)); dash.line(to: point(29, target))
            dash.setLineDash([4, 3], count: 2, phase: 0)
            dash.lineWidth = 1.5
            goal.setStroke()
            dash.stroke()
        }
        let curve = NSBezierPath()
        curve.lineWidth = 2.3
        curve.lineJoinStyle = .round
        line.setStroke()
        line.setFill()
        for (i, avg) in t.averages.enumerated() {
            guard let avg else { continue }
            let p = point(i, avg)
            if i == 0 || t.averages[i-1] == nil { curve.move(to: p) } else { curve.line(to: p) }
            if i == 29 || t.averages[i+1] == nil {
                NSBezierPath(ovalIn: NSRect(x: p.x - 2.8, y: p.y - 2.8, width: 5.6, height: 5.6)).fill()
            }
        }
        curve.stroke()
        text(Date(timeIntervalSince1970: Double((t.end - 29) * 60)).formatted(date: .omitted, time: .shortened), 0, base + 3, 10, soft)
        text("Now", width - 23, base + 3, 10, soft)
        let usual = t.typical.map { String(format: "%.1f W", $0) } ?? "Learning"
        let budget = t.ac ? "\(t.sampleCount)" : t.target.map { String(format: "%.1f W", $0) } ?? t.goalRate
        for (i, metric) in [(t.interval == 1 ? "5 min avg" : "Sampling", t.interval == 1 ? t.averageLabel : "5 min", line), ("7-day median", usual, ink), (t.ac ? "AC samples" : "\(t.hours) h goal", budget, goal)].enumerated() {
            let x = [0, width * 0.346, width * 0.753][i]
            text(metric.0, x, base + 23, 11, soft)
            text(metric.1, x, base + 38, 14, metric.2, .semibold)
        }
    }
}

let app = NSApplication.shared
if let identifier = Bundle.main.bundleIdentifier,
   let existing = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
    .first(where: { $0.processIdentifier != getpid() && !$0.isTerminated }) {
    existing.activate()
    exit(0)
}
app.setActivationPolicy(.accessory)
let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
let size = NSSize(width: 312, height: 352)
let widget = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
widget.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
widget.isOpaque = false
widget.backgroundColor = .clear
widget.hidesOnDeactivate = false
widget.isMovableByWindowBackground = true
widget.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
widget.hasShadow = true
let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1024, height: 768)
widget.setFrameTopLeftPoint(NSPoint(x: screen.minX + 24, y: screen.maxY - 24))
widget.setFrameAutosaveName("PowerWatchPosition")
if widget.frame.size != size {
    let saved = widget.frame
    widget.setFrame(NSRect(x: saved.minX, y: max(screen.minY, saved.maxY - size.height), width: size.width, height: size.height), display: false)
}
let view = NSView(frame: NSRect(origin: .zero, size: size))
view.wantsLayer = true
view.layer?.cornerRadius = 21
view.layer?.cornerCurve = .continuous
view.layer?.backgroundColor = NSColor(srgbRed: 0.065, green: 0.105, blue: 0.128, alpha: 0.97).cgColor
widget.contentView = view
let muted = NSColor(srgbRed: 0.72, green: 0.79, blue: 0.81, alpha: 1)
let mint = NSColor(srgbRed: 0.51, green: 0.93, blue: 0.79, alpha: 1)
let amber = NSColor(srgbRed: 1, green: 0.78, blue: 0.42, alpha: 1)
func label(_ y: Int, _ points: CGFloat, _ weight: NSFont.Weight, _ color: NSColor) -> NSTextField {
    let t = NSTextField(labelWithString: "")
    t.font = .systemFont(ofSize: points, weight: weight)
    t.textColor = color
    t.frame = NSRect(x: 18, y: y, width: 276, height: Int(points * 1.4) + 2)
    t.lineBreakMode = .byTruncatingTail
    view.addSubview(t)
    return t
}
let heading = label(313, 13, .medium, muted)
let value = label(259, 34, .semibold, mint)
let cause = label(239, 15, .semibold, .white)
let chart = Chart(frame: NSRect(x: 20, y: 122, width: 272, height: 108))
chart.appearance = NSAppearance(named: .darkAqua)
view.addSubview(chart)
let comparison = label(239, 13, .medium, muted)
comparison.alignment = .right
comparison.frame.origin.x = 214
comparison.frame.size.width = 80
let counts = label(98, 13, .regular, muted)
let leader = label(77, 13, .regular, muted)
let memory = label(56, 13, .regular, muted)
let button = NSButton(title: "Copy cleanup prompt", target: nil, action: #selector(Controls.copyPrompt))
button.frame = NSRect(x: 20, y: 14, width: 272, height: 33)
button.isBordered = false
button.wantsLayer = true
button.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.12).cgColor
button.layer?.cornerRadius = 10
button.font = .systemFont(ofSize: 13, weight: .semibold)
button.contentTintColor = .white
button.appearance = NSAppearance(named: .darkAqua)
view.addSubview(button)
let monitor = Monitor()
let updates = MainActor.assumeIsolated { Updates() }
let widgetVisibility = monitor.$prefs.map(\.showWidget).removeDuplicates().sink { show in
    if show { widget.orderBack(nil) } else { widget.orderOut(nil) }
}
var reading: Reading { monitor.reading }
var timer: Timer?

class Controls: NSObject {
    @objc func copyPrompt() {
        let board = NSPasteboard.general
        board.clearContents()
        button.title = board.setString(monitor.cleanup, forType: .string) ? "Copied to clipboard" : "Copy failed — try again"
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            button.title = "Copy cleanup prompt"
        }
    }
    @objc func refresh() { monitor.refresh() }
    @objc func showHide() {
        monitor.prefs.showWidget.toggle()
        monitor.save()
    }
    @objc func reviewStorage() { monitor.reviewingStorage = true; openWindow(1) }
    @objc func openSettings() { openWindow(1) }
    @objc func keepProcess(_ sender: NSMenuItem) {
        if let task = sender.representedObject as? TaskSample { monitor.feedback(task,.keep) }
    }
    @objc func quitProcess(_ sender: NSMenuItem) {
        if let task = sender.representedObject as? TaskSample {
            NSApp.activate(ignoringOtherApps:true)
            monitor.confirmQuit(task)
        }
    }
    @objc func sessions() { openWindow(6) }
    @objc func dashboard() { openWindow(0) }
    @objc func diagnostics() { openWindow(2) }
    @objc func endOverride() { monitor.stopOverride() }
    @objc func activity() { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")) }
    @objc func quit() { app.terminate(nil) }
}
value.toolTip = "Estimated system watts on AC or battery draw and estimated percent per hour."
cause.toolTip = "Current warning or power source. Open PowerWatch for more details."
memory.toolTip = "Memory pressure measures how hard macOS is working to make RAM available."
comparison.toolTip = "Current power draw divided by your target. Below 1× is on budget."
counts.toolTip = "Test jobs and temporary PostgreSQL servers can be active or waiting. Confirm before closing."
leader.toolTip = "One fully occupied CPU core is 100%."
button.toolTip = "Copy the displayed snapshot without refreshing. No workload changes until you act."
let actions = Controls()
button.target = actions
let statusMenu = NSMenu()
let menuChart = Chart(frame: NSRect(x: 0, y: 0, width: 304, height: 143))
let menuBlock = NSMenuItem()
menuBlock.view = menuChart
let sessionAction = statusMenu.addItem(withTitle:"Processes…", action:#selector(Controls.sessions), keyEquivalent:"p")
sessionAction.toolTip = "Inspect idle time, session trees and local learning. Quit requires your confirmation."
let storageAction = statusMenu.addItem(withTitle: "Review storage…", action: #selector(Controls.reviewStorage), keyEquivalent: "")
let reportAction = statusMenu.addItem(withTitle: "View latest report…", action: #selector(Controls.diagnostics), keyEquivalent: "")
statusMenu.addItem(withTitle: "Open PowerWatch…", action: #selector(Controls.dashboard), keyEquivalent: "o")
statusMenu.addItem(withTitle: "Copy cleanup prompt", action: #selector(Controls.copyPrompt), keyEquivalent: "").toolTip = button.toolTip
statusMenu.addItem(.separator())
statusMenu.addItem(menuBlock)
statusMenu.addItem(.separator())
let cpuItems = (0..<3).map { _ in statusMenu.addItem(withTitle: "", action: nil, keyEquivalent: "") }
statusMenu.addItem(.separator())
let pressureItem = statusMenu.addItem(withTitle: "", action: nil, keyEquivalent: "")
let memoryItems = (0..<3).map { _ in statusMenu.addItem(withTitle: "", action: nil, keyEquivalent: "") }
for row in cpuItems + memoryItems {
    row.toolTip = "PID is a temporary process ID. CPU is per core. Resident memory can include shared pages."
}
statusMenu.addItem(.separator())
let overrideAction = statusMenu.addItem(withTitle: "End temporary override", action: #selector(Controls.endOverride), keyEquivalent: "")
statusMenu.addItem(withTitle: "Settings…", action: #selector(Controls.openSettings), keyEquivalent: "")
statusMenu.addItem(withTitle: "AI diagnostics…", action: #selector(Controls.diagnostics), keyEquivalent: "")
statusMenu.addItem(withTitle: "Open Activity Monitor", action: #selector(Controls.activity), keyEquivalent: "")
statusMenu.addItem(withTitle: "Refresh", action: #selector(Controls.refresh), keyEquivalent: "")
let widgetAction = statusMenu.addItem(withTitle: "", action: #selector(Controls.showHide), keyEquivalent: "")
statusMenu.addItem(withTitle: "Quit PowerWatch", action: #selector(Controls.quit), keyEquivalent: "")
for row in statusMenu.items where row.action != nil { row.target = actions }
MainActor.assumeIsolated {
    statusMenu.insertItem(withTitle: "Check for Updates…", action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: "", at: statusMenu.numberOfItems - 1).target = updates.controller
}
item.menu = statusMenu

// Keep the menu on screen in sync even when it stays open across multiple checks.
func menu() {
    menuChart.trend = monitor.trend
    menuChart.header = reading
    menuChart.toolTip = chart.toolTip
    menuChart.needsDisplay = true
    pressureItem.title = "Memory pressure · \(reading.memory)"
    let largest = reading.largest
    func options(_ pid: String) -> NSMenu? {
        guard let task = reading.tasks.first(where:{ String($0.pid) == pid }), task.actionable,
              monitor.tracker.groups.contains(where:{ !$0.protected && $0.members.contains { $0.id == task.id } }) else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let sent = monitor.requestedQuits.contains(task.id)
        if monitor.rules.learning && !sent {
            let kept = monitor.tracker.choices[task.id]?.choice == .keep
            let keep = menu.addItem(withTitle:kept ? "Kept" : "Keep",action:#selector(Controls.keepProcess(_:)),keyEquivalent:"")
            keep.isEnabled = !kept
            keep.toolTip = "Record Keep for this launch and exclude the group from cleanup suggestions."
        }
        let quit = menu.addItem(withTitle:sent ? "Quit requested" : "Quit PID \(pid)…",action:#selector(Controls.quitProcess(_:)),keyEquivalent:"")
        quit.isEnabled = !sent
        quit.toolTip = "Confirm before requesting that this process quit. Its clients may disconnect."
        for item in menu.items { item.target = actions; item.representedObject = task }
        return menu
    }
    for i in cpuItems.indices {
        cpuItems[i].isHidden = i >= reading.top.count
        memoryItems[i].isHidden = i >= largest.count
        if i < reading.top.count {
            let p = reading.top[i]
            cpuItems[i].submenu = options(p.pid)
            cpuItems[i].title = "\(p.name)  ·  \(Int(p.cpu))% CPU  ·  PID \(p.pid)"
        }
        if i < largest.count {
            let p = largest[i]
            memoryItems[i].submenu = options(p.pid)
            memoryItems[i].title = "\(p.name)  ·  \(p.mib) MiB resident  ·  PID \(p.pid)"
        }
    }
    sessionAction.title = monitor.reminder.isEmpty ? "Processes…" : "Review · " + monitor.reminder
    storageAction.isHidden = !monitor.overLimit
    reportAction.isHidden = !monitor.reportReady
    overrideAction.isHidden = !monitor.prefs.overriding(at: Date())
    widgetAction.title = monitor.prefs.showWidget ? "Hide desktop widget" : "Show desktop widget"
}

func render(_ r: Reading, _ now: Date) {
    let time = now.formatted(date: .omitted, time: .shortened)
    heading.stringValue = "PowerWatch    ·    \(r.level.map { "\($0)%" } ?? "—")    ·    \(time)"
    let tint = r.reason == nil ? mint : amber
    let title = NSMutableAttributedString(string: r.draw, attributes: [.font: value.font!, .foregroundColor: tint])
    if let rate = r.rate {
        title.append(NSAttributedString(string: "   \(rate)", attributes: [.font: NSFont.systemFont(ofSize: 20, weight: .medium), .foregroundColor: muted]))
    }
    value.attributedStringValue = title
    let trend = monitor.trend
    chart.trend = trend
    chart.needsDisplay = true
    chart.toolTip = r.external ? "Estimated system draw on external power. Adapter power also includes charging." : """
    Estimated battery use per hour. Goal of \(trend.hours) h at \(trend.goalRate).
    Bars show watts by minute. The line shows the 5-minute average. Dashes mark the goal.
    Median of \(monitor.stats[false]?.eligible ?? 0) on-battery readings in the past 7 days, shown after 60 readings.
    """
    comparison.stringValue = r.external ? "AC" : r.comparison
    cause.stringValue = r.reason ?? (r.external ? "External power" : r.watts == nil ? "Battery data unavailable" : "On battery")
    counts.stringValue = r.sampled ? "\(r.tests) Python test \(r.tests == 1 ? "run" : "runs")    ·    \(r.databases) temp Postgres" : "Process data unavailable"
    leader.stringValue = r.top.first.map { "Most CPU    \($0.name)  ·  \(Int($0.cpu))%" } ?? ""
    memory.stringValue = "Memory pressure    \(r.memory)"
    item.button?.title = (monitor.reportReady || !monitor.reminder.isEmpty ? "● " : "") + (r.reason == nil ? "" : "⚠︎ ") + r.usage
    item.button?.toolTip = [cause, counts, leader, memory].map(\.stringValue).joined(separator: "\n") + "\n" + trend.summary + (monitor.reminder.isEmpty ? "" : "\n" + monitor.reminder)
}

let window = NSWindow(contentViewController: NSHostingController(rootView: Dashboard(model: monitor, updates: updates)))
window.title = "PowerWatch"
window.styleMask = [.titled, .closable, .miniaturizable]
window.isReleasedWhenClosed = false
window.center()
window.setFrameAutosaveName("PowerWatchDashboard")
window.setContentSize(NSSize(width: 796, height: 722))

func openWindow(_ tab: Int) {
    monitor.tab = tab
    if tab == 2 { monitor.reportReady = false; render(reading, monitor.updated); menu() }
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    MainActor.assumeIsolated {
        if !monitor.reviewingStorage && updates.notes.first?.isNew(in: .standard) == true {
            updates.showingNotes = true
        }
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) { updates.start() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openWindow(window.isVisible ? monitor.tab : 0)
        return true
    }
    func applicationWillTerminate(_ notification: Notification) { monitor.mark("Quit"); monitor.cancel() }
}
let delegate = Delegate()
app.delegate = delegate
monitor.changed = {
    render(reading, monitor.updated)
    menu()
    guard !monitor.sleeping else { return }
    let seconds = Double(monitor.prefs.interval * 60)
    if timer?.timeInterval != seconds {
        timer?.invalidate()
        let sampling = Timer(timeInterval: seconds, repeats: true) { _ in monitor.refresh(scheduled: true) }
        sampling.tolerance = 4
        RunLoop.main.add(sampling, forMode: .common)
        timer = sampling
    }
}
let workspace = NSWorkspace.shared.notificationCenter
workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
    timer?.invalidate()
    timer = nil
    monitor.mark("Sleep")
}
workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in monitor.mark("Wake"); monitor.refresh(scheduled: true) }
monitor.refresh(scheduled: true)
if !CommandLine.arguments.contains("--login") { openWindow(0) }
app.run()
