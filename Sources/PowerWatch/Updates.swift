import Sparkle
import SwiftUI
import PowerWatchCore

@MainActor
final class Updates: NSObject, ObservableObject, @preconcurrency SPUStandardUserDriverDelegate {
    let version: String
    let build: String
    let notes: [Release]
    lazy var controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: self)
    @Published var available: String?
    @Published var showingNotes = false
    @Published var error = ""
    @Published var canCheck = false
    @Published var started = false
    @Published var automatic = false
    @Published var lastCheck: Date?

    override init() {
        let bundle = Bundle.main
        version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unbundled"
        build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        var failure = ""
        do {
            guard let url = bundle.url(forResource: "CHANGELOG", withExtension: "md") else {
                throw CocoaError(.fileNoSuchFile)
            }
            let parsed = try Release.parse(String(contentsOf: url, encoding: .utf8))
            guard parsed.first?.id == version else { throw CocoaError(.fileReadCorruptFile) }
            notes = parsed
        } catch {
            notes = []
            failure = "Release notes unavailable. \(error.localizedDescription)"
        }
        super.init()
        self.error = failure
    }

    func start() {
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            error = "Build the PowerWatch app bundle to use updates."
            return
        }
        let updater = controller.updater
        do { try updater.start() }
        catch { self.error = "Updates unavailable. \(error.localizedDescription)"; return }
        started = true
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        updater.publisher(for: \.lastUpdateCheckDate).assign(to: &$lastCheck)
        updater.publisher(for: \.automaticallyChecksForUpdates)
            .combineLatest(updater.publisher(for: \.automaticallyDownloadsUpdates)) { $0 && $1 }
            .removeDuplicates().assign(to: &$automatic)
    }

    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        false
    }

    func standardUserDriverWillHandleShowingUpdate(_ show: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        if !show { available = update.displayVersionString }
    }

    func standardUserDriverWillFinishUpdateSession() { available = nil }

    func setAutomatic(_ enabled: Bool) {
        let updater = controller.updater
        if enabled { updater.automaticallyChecksForUpdates = true }
        updater.automaticallyDownloadsUpdates = enabled
        if !enabled { updater.automaticallyChecksForUpdates = false }
    }
}

struct UpdateSettings: View {
    @ObservedObject var updates: Updates

    var body: some View {
        Section("PowerWatch") {
            LabeledContent("Installed version", value: "\(updates.version)  ·  Build \(updates.build)")
                .help("The version identifies a release. The build number tells the updater which package is newer.")
            HStack {
                Button("What’s New") { updates.showingNotes = true }
                    .disabled(updates.notes.isEmpty).help("Reopen the release notes for this version and browse earlier changes offline.")
                Spacer()
                Button(updates.available.map { "Review version \($0)…" } ?? "Check for Updates…") { updates.controller.checkForUpdates(nil) }
                    .disabled(!updates.canCheck).help("Check once now. Your automatic update preference stays the same.")
            }
            if !updates.error.isEmpty { Text(updates.error).foregroundStyle(.orange) }
        }
        Section("Updates") {
            Toggle("Automatically install updates", isOn: Binding(get: { updates.automatic }, set: updates.setAutomatic))
                .disabled(!updates.started)
                .help("Turn off scheduled checks and automatic downloads. You can still check manually. An update already staged may install on quit.")
            Text(!updates.started ? "The updater could not start." : updates.automatic ? "PowerWatch checks daily. Signed updates install when you quit PowerWatch. macOS may ask for permission. Your Mac won’t restart." : "Scheduled checks and downloads are off. You can check manually. An update already downloaded may still install when you quit PowerWatch.")
                .fixedSize(horizontal: false, vertical: true)
            LabeledContent("Last check", value: updates.lastCheck?.formatted(date: .abbreviated, time: .shortened) ?? "No checks yet")
                .help("Time of the last update check, including unsuccessful attempts.")
            if let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String, feed.hasPrefix("http://127.0.0.1:") {
                Text("Private preview · This test build checks a local server for signed updates. No update request leaves this Mac.")
                    .foregroundStyle(.secondary).help(feed)
            } else {
                Text("Checks contact GitHub for signed releases. Until a signed release is available, update by building the latest source. No monitoring data, process names or system profile are sent.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct ReleaseNotes: View {
    @ObservedObject var updates: Updates
    @Environment(\.dismiss) private var dismiss
    @State private var all = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 58, height: 58)
                VStack(alignment: .leading, spacing: 4) {
                    Text(all ? "PowerWatch changelog" : "What’s New in PowerWatch").font(.title.bold())
                    Text("Version \(updates.version)  ·  Build \(updates.build)").foregroundStyle(.secondary)
                }
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(all ? updates.notes : Array(updates.notes.prefix(1))) { release in
                        if all {
                            HStack {
                                Text(release.id).font(.title3.bold())
                                Spacer()
                                Text(release.date).foregroundStyle(.secondary)
                            }
                        }
                        ForEach(release.changes.indices, id: \.self) { i in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(release.changes[i].title).font(.headline)
                                Text(release.changes[i].detail).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        if all { Divider() }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 10)
            }.id(all).textSelection(.enabled)
            HStack {
                Button(all ? "Latest changes" : "Full changelog") { all.toggle() }
                    .help("Switch between this version and all release notes included with the app.")
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                    .help("Close these notes. You can reopen them in Settings → Updates.")
            }
        }
        .padding(26).frame(width: 502, height: all ? 538 : 416)
        .onAppear { updates.notes.first?.markSeen(in: .standard) }
    }
}
