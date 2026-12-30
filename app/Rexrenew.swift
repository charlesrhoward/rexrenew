// Rexrenew: a menu bar and Dock app around ~/.local/bin/rexrenew.
// Saves which agent conversation runs in each Rex pane, schedules a save every
// 15 minutes, and resumes the panes after a reboot. Both schedules are LaunchAgents
// inside this app (Contents/Library/LaunchAgents), registered with SMAppService, so
// System Settings shows them as one "Rexrenew" switch under Allow in Background.
// Clicking the Dock icon opens the restore window. Opening this app also opens Rex
// when it is closed, so a restore never fails because Rex was not running.
// Build: app/build.sh (icons go in ./icons/)

import AppKit
import OSLog
import ServiceManagement
import SwiftUI

private let home = FileManager.default.homeDirectoryForCurrentUser.path
private let runnerPath = home + "/.local/bin/rexrenew-run"
private let stateDir = home + "/.local/state/rexrenew"
private let autoSaveLabel = "io.github.charlesrhoward.rexurrect.autosave"
private let autoRestoreLabel = "io.github.charlesrhoward.rexurrect.autorestore"
private let autoRestoreKey = "wantsAutoRestore"
private let autoOpenWithinSecondsOfBoot: TimeInterval = 30 * 60
private let autoRestoreGiveUpSeconds: TimeInterval = 12 * 60
private let autoRestoreStartGraceSeconds: TimeInterval = 2 * 60
private let fallbackMenuBarSymbol = "arrow.triangle.2.circlepath"
private let menuBarIconSize = NSSize(width: 18, height: 18)
private let openAtLoginKey = "wantsOpenAtLogin"
private let rexBundleID = "com.superlogical.rex"
private let rexCLIPath = home + "/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"
private let rexServerWaitAttempts = 40
private let rexServerWaitIntervalNanoseconds: UInt64 = 500_000_000

/// The custom menu bar icon bundled by build.sh (MenuBarIcon.pdf/.svg/.png), drawn as a template image.
private let customMenuBarIcon: NSImage? = {
    // Prefer the pre-rendered template. AppKit logs graphics errors decoding the SVG mask.
    for fileExtension in ["png", "pdf", "svg"] {
        guard let url = Bundle.main.url(forResource: "MenuBarIcon", withExtension: fileExtension),
              let image = NSImage(contentsOf: url) else { continue }
        image.isTemplate = true
        image.size = menuBarIconSize
        return image
    }
    return nil
}()

// MARK: - Background agents

/// The app's LaunchAgents (Contents/Library/LaunchAgents/<label>.plist, written by build.sh).
enum BackgroundAgent {
    static let log = Logger(subsystem: "io.github.charlesrhoward.rexurrect", category: "agents")

    static func service(_ label: String) -> SMAppService { SMAppService.agent(plistName: "\(label).plist") }

    static func describe(_ status: SMAppService.Status) -> String {
        switch status {
        case .enabled: "enabled"
        case .notRegistered: "notRegistered"
        case .requiresApproval: "requiresApproval"
        case .notFound: "notFound"
        @unknown default: "unknown(\(status.rawValue))"
        }
    }

    /// Registers (or unregisters) and logs the outcome; returns the error text, if any.
    @discardableResult
    static func set(_ label: String, _ enabled: Bool) -> String? {
        let service = service(label)
        do {
            if enabled { try service.register() } else { try service.unregister() }
            log.notice("\(enabled ? "register" : "unregister", privacy: .public) \(label, privacy: .public): \(describe(service.status), privacy: .public)")
            return nil
        } catch {
            log.error("\(enabled ? "register" : "unregister", privacy: .public) \(label, privacy: .public) failed: \(error.localizedDescription, privacy: .public); status \(describe(service.status), privacy: .public)")
            return error.localizedDescription
        }
    }

    static func isEnabled(_ label: String) -> Bool { service(label).status == .enabled }

    /// Whether launchd is running the job right now, or hasn't run it yet this session ("runs = 0").
    static func isRunningOrPending(_ label: String) -> Bool {
        let launchctl = Process()
        let pipe = Pipe()
        launchctl.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        launchctl.arguments = ["print", "gui/\(getuid())/\(label)"]
        launchctl.standardOutput = pipe
        launchctl.standardError = FileHandle.nullDevice
        guard (try? launchctl.run()) != nil else { return false }
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        launchctl.waitUntilExit()
        return output.contains("state = running") || output.range(of: #"runs = 0\b"#, options: .regularExpression) != nil
    }

    /// Whether launchd has the job loaded. SMAppService can report .enabled for an agent that
    /// launchd never loaded (right after a loose copy with the same label was removed).
    static func isLoaded(_ label: String) -> Bool {
        let launchctl = Process()
        launchctl.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        launchctl.arguments = ["print", "gui/\(getuid())/\(label)"]
        launchctl.standardOutput = FileHandle.nullDevice
        launchctl.standardError = FileHandle.nullDevice
        guard (try? launchctl.run()) != nil else { return false }
        launchctl.waitUntilExit()
        return launchctl.terminationStatus == 0
    }

    /// Remembered so a rebuild, which can drop the registration, puts it back.
    static func wanted(_ label: String) -> Bool { UserDefaults.standard.bool(forKey: "wants.\(label)") }
    static func setWanted(_ label: String, _ wanted: Bool) { UserDefaults.standard.set(wanted, forKey: "wants.\(label)") }

    /// Unloads and deletes a loose ~/Library/LaunchAgents plist from an older install.
    /// Returns true when one was there, so the caller can register the app's own copy instead.
    static func removeLegacy(_ label: String) -> Bool {
        let path = home + "/Library/LaunchAgents/\(label).plist"
        guard FileManager.default.fileExists(atPath: path) else { return false }
        let launchctl = Process()
        launchctl.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        launchctl.arguments = ["bootout", "gui/\(getuid())/\(label)"]
        launchctl.standardOutput = FileHandle.nullDevice
        launchctl.standardError = FileHandle.nullDevice
        if (try? launchctl.run()) != nil {
            launchctl.waitUntilExit()
        }
        try? FileManager.default.removeItem(atPath: path)
        return true
    }
}

// MARK: - CLI output

struct CheckpointStatus: Decodable {
    let latestSavedAt: String?
    let latestPanes: Int
    let verifiedChats: Int?
    let reviewNeeded: Int?
    let shutdownFallback: Bool?
    let bootTime: String
    let restoreFile: String?
    let restoreSavedAt: String?
    // Absent from older CLIs.
    let restoredThisBoot: Bool?
    let restoreRunning: Bool?
    let autoRestoreStarted: Bool?
    let autoRestoreFinished: Bool?
    /// Why the last save was refused (most agent panes vanished at once), if it still is.
    let saveHeld: String?
}

struct CheckpointSummary: Decodable, Identifiable {
    let file: String
    let savedAt: String
    let panes: Int
    let name: String?
    let beforeBoot: Bool
    var id: String { file }
    var day: Date { Calendar.current.startOfDay(for: parseDate(savedAt) ?? .distantPast) }
    var label: String {
        guard let date = parseDate(savedAt) else { return savedAt }
        let dayLabel = Calendar.current.isDateInToday(date) ? "Today" : date.formatted(.dateTime.month().day())
        return "\(dayLabel), \(date.formatted(date: .omitted, time: .shortened)) · \(panes) \(panes == 1 ? "pane" : "panes")"
    }
}

enum CheckpointSelection {
    case latest, login, saved(String)
}

struct PlanItem: Decodable, Identifiable {
    var id: String {
        listID ?? [blockId ?? "", sessionLabel, windowLabel, command].joined(separator: "\u{0}")
    }
    var listID: String?
    let sessionId: String?
    let windowId: String?
    let blockId: String?
    let sessionLabel: String
    let windowLabel: String
    let program: String
    let source: String
    let requiresReview: Bool?
    var needsReview: Bool { requiresReview ?? ["relaunch", "continue"].contains(source) }
    let command: String
    let action: String
    let detail: String
    let reason: String?
    let note: String?

    private enum CodingKeys: String, CodingKey {
        case sessionId, windowId, blockId, sessionLabel, windowLabel, program, source, requiresReview, command, action, detail, reason, note
    }
}

// Keep the checkpoint's order even when split panes appear apart in the block list.
// Old previews lack IDs. Never infer a split from two tabs having the same name.
private extension Array where Element == PlanItem {
    func orderedGroups(by key: (PlanItem) -> String) -> [(String, [PlanItem])] {
        var order: [String] = []
        var groups: [String: [PlanItem]] = [:]
        for item in self {
            let id = key(item)
            if groups[id] == nil { order.append(id) }
            groups[id, default: []].append(item)
        }
        return order.map { ($0, groups[$0]!) }
    }
}

struct SavedTab: Identifiable {
    let id: String
    let title: String
    let panes: [PlanItem]
}

struct SavedSession: Identifiable {
    let id: String
    let name: String
    let tabs: [SavedTab]

    static func group(_ items: [PlanItem]) -> [SavedSession] {
        items.orderedGroups { $0.sessionId ?? "label:\($0.sessionLabel)" }.map { id, items in
            let tabs = items.orderedGroups { $0.windowId ?? "pane:\($0.id)" }.map { window, panes in
                let label = panes[0].windowLabel
                return SavedTab(id: window, title: label.isEmpty ? "Untitled tab" : label, panes: panes)
            }
            let name = items[0].sessionLabel
            return SavedSession(id: id, name: name.isEmpty ? "Untitled session" : name, tabs: tabs)
        }
    }
}

struct RestoreResult: Decodable {
    let file: String
    let savedAt: String
    let applied: Bool
    let items: [PlanItem]
    let sessions: [SavedSession]
    var tabCount: Int { sessions.reduce(0) { $0 + $1.tabs.count } }

    private enum CodingKeys: String, CodingKey {
        case file, savedAt, applied, items
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        file = try container.decode(String.self, forKey: .file)
        savedAt = try container.decode(String.self, forKey: .savedAt)
        applied = try container.decode(Bool.self, forKey: .applied)
        let decoded = try container.decode([PlanItem].self, forKey: .items)
        items = decoded.enumerated().map { index, item in
            var copy = item
            copy.listID = "\(index)\u{0}\(item.blockId ?? "")\u{0}\(item.sessionLabel)\u{0}\(item.windowLabel)\u{0}\(item.command)"
            return copy
        }
        sessions = SavedSession.group(items)
    }
}

private struct CLIError: Decodable { let error: String }

// MARK: - Helpers

private struct ProcessOutput {
    let code: Int32
    let stdout: String
    let stderr: String
}

/// Runs a command off the main thread and returns its exit code, stdout, and stderr separately.
private func runProcess(_ path: String, _ arguments: [String]) async -> ProcessOutput {
    await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe
            do {
                try process.run()
            } catch {
                continuation.resume(returning: ProcessOutput(code: -1, stdout: "", stderr: "Could not run \(path): \(error.localizedDescription)"))
                return
            }
            var stdoutData = Data()
            var stderrData = Data()
            let group = DispatchGroup()
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                group.leave()
            }
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                group.leave()
            }
            group.wait()
            process.waitUntilExit()
            continuation.resume(returning: ProcessOutput(
                code: process.terminationStatus,
                stdout: String(decoding: stdoutData, as: UTF8.self),
                stderr: String(decoding: stderrData, as: UTF8.self)
            ))
        }
    }
}

/// Runs rexrenew with --json and decodes stdout, or returns the CLI's error message.
private func runCheckpointJSON<T: Decodable>(_ type: T.Type, _ arguments: [String]) async -> Result<T, Error> {
    let result = await runProcess(runnerPath, arguments + ["--json"])
    let data = Data(result.stdout.utf8)
    if let value = try? JSONDecoder().decode(T.self, from: data) { return .success(value) }
    let fallback = [result.stdout, result.stderr]
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .first { !$0.isEmpty } ?? "CLI exited with status \(result.code)"
    let message = (try? JSONDecoder().decode(CLIError.self, from: data))?.error ?? fallback
    return .failure(NSError(domain: "Rexrenew", code: 1, userInfo: [NSLocalizedDescriptionKey: message]))
}

private let isoParser: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter
}()

private func parseDate(_ text: String?) -> Date? { text.flatMap { isoParser.date(from: $0) } }

private func describe(_ date: Date?) -> String {
    guard let date else { return "never" }
    let formatter = DateFormatter()
    formatter.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "MMM d, HH:mm"
    return formatter.string(from: date)
}

// A search narrows every selection action, including Resume. Clearing it
// brings back the previous choices outside the filter.
struct OutlineSelection {
    var query = ""
    var selected: Set<String> = []
    var collapsed: Set<String> = []
    var expanded: Set<String> = []

    init(_ items: [PlanItem] = []) {
        selected = Set(items.filter { $0.action == "run" && !$0.needsReview }.compactMap(\.blockId))
    }

    func visible(_ items: [PlanItem]) -> [PlanItem] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return items }
        return items.filter { item in
            [item.sessionLabel, item.windowLabel, item.program, item.command].contains { $0.localizedCaseInsensitiveContains(term) }
        }
    }

    func eligible(_ items: [PlanItem]) -> Set<String> {
        Set(items.filter { $0.action == "run" || $0.reason == "closed" }.compactMap(\.blockId))
    }

    mutating func toggle(_ items: [PlanItem]) {
        let ids = eligible(items)
        if ids.isSubset(of: selected) { selected.subtract(ids) }
        else { selected.formUnion(ids) }
    }

    func chosen(_ items: [PlanItem]) -> [PlanItem] {
        visible(items).filter { item in
            (item.action == "run" || item.reason == "closed") && item.blockId.map(selected.contains) == true
        }
    }
}

enum SectionChoice: String, CaseIterable {
    case restore = "Restore", readiness = "Readiness", history = "History", machines = "Macs"
}

struct Preflight: Decodable {
    struct Row: Decodable, Identifiable {
        let blockId, session, tab, program, state, detail: String
        var id: String { blockId }
    }
    let checkedAt: String
    let savedAt: String?
    let held: Bool
    let ready, review, excluded: Int
    let items: [Row]
    var prioritized: [Row] {
        items.filter { !["ready","shell"].contains($0.state) } +
        items.filter { $0.state == "ready" } + items.filter { $0.state == "shell" }
    }
}

struct HistoryHit: Decodable, Identifiable {
    let file, savedAt, session, tab, program: String
    let name: String?
    let blocks: [String]
    var id: String { file }
}

struct HostSummary: Decodable, Identifiable {
    let label, state: String
    let local: Bool
    let sessions, panes, verified, review: Int?
    let savedAt, checkedAt: String?
    var id: String { (local ? "local:" : "host:") + label }
    var advice: String {
        switch state {
        case "Unreachable": return "Check the Rex connection and wake this host."
        case "No report": return "Install Rexrenew and run Save Now on this host."
        case "Stale": return "Check the host’s auto-save job or wake the Mac."
        case "Held": return "Review the last good save before replacing it."
        case "Save failed": return "Open Rex on this host and retry Save Now."
        case "Review": return "Open Readiness on this Mac to inspect missing IDs."
        case "Current": return "Recent successful save check"
        default: return "Check the clock and save on this Mac."
        }
    }
}

// MARK: - Model

@MainActor
final class CheckpointModel: ObservableObject {
    static let shared = CheckpointModel()

    @Published var section = SectionChoice.restore
    @Published var preflight: Preflight?
    @Published var hosts: [HostSummary] = []
    @Published var historyQuery = ""
    @Published var historyHits: [HistoryHit] = []
    @Published var searched = ""
    @Published var sectionError: String?
    @Published var loadingSection: SectionChoice?
    private var sectionGeneration = 0

    func navigate(_ next: SectionChoice) {
        section = next
        sectionError = nil
        sectionGeneration += 1
        loadingSection = nil
        if next == .readiness || next == .machines { Task { await reloadSection(next) } }
        if next == .restore && plan == nil && !isBusy { Task { await loadPlan(.latest) } }
    }

    func reloadSection(_ next: SectionChoice) async {
        guard section == next else { return }
        sectionGeneration += 1
        let generation = sectionGeneration
        sectionError = nil
        loadingSection = next
        defer { if generation == sectionGeneration { loadingSection = nil } }
        switch next {
        case .readiness:
            preflight = nil
            let result = await runCheckpointJSON(Preflight.self, ["check"])
            guard generation == sectionGeneration else { return }
            do { preflight = try result.get() } catch { sectionError = error.localizedDescription }
        case .machines:
            hosts = []
            let result = await runCheckpointJSON([HostSummary].self, ["hosts"])
            guard generation == sectionGeneration else { return }
            do { hosts = try result.get() } catch { sectionError = error.localizedDescription }
        case .history:
            historyHits = []
            let query = historyQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else { searched = ""; return }
            let result = await runCheckpointJSON([HistoryHit].self, ["search", query])
            guard generation == sectionGeneration else { return }
            searched = query
            do { historyHits = try result.get() } catch { sectionError = error.localizedDescription }
        case .restore: break
        }
    }

    func previewHit(_ hit: HistoryHit) async {
        guard !mutatingOperationInFlight else { return }
        section = .restore
        lastMessage = nil
        await loadPlan(.saved(hit.file))
        guard let current = plan, current.file == hit.file else { return }
        guard current.savedAt == hit.savedAt else {
            outline.selected.removeAll()
            planError = "This checkpoint changed. Search again to review the new copy."
            plan = nil
            return
        }
        outline.selected.formIntersection(hit.blocks)
        let matched = current.items.filter { hit.blocks.contains($0.blockId ?? "") }
        outline.collapsed = Set(current.sessions.compactMap { session in
            matched.contains { $0.sessionId == session.id } ? nil : session.id
        })
        lastMessage = "Only matching eligible conversations are preselected."
    }

    @Published var status: CheckpointStatus?
    @Published var plan: RestoreResult?
    @Published private(set) var checkpoints: [CheckpointSummary] = []
    @Published var outline = OutlineSelection()
    @Published private(set) var pins: [CheckpointSummary] = []
    var chosen: [PlanItem] { outline.chosen(plan?.items ?? []) }
    var currentPin: CheckpointSummary? { pins.first { $0.file == plan?.file } }
    private var selection: CheckpointSelection = .latest
    @Published var planError: String?
    @Published var lastMessage: String?
    @Published private var busyCount = 0
    var isBusy: Bool { busyCount > 0 }
    private var mutatingOperationInFlight = false
    private var manualOpenPending = false
    private var waitingForAutoRestore = false
    private var statusGeneration = 0
    private var appliedStatusGeneration = 0
    private var planGeneration = 0
    @Published var autoSaveEnabled = BackgroundAgent.isEnabled(autoSaveLabel)
    @Published var autoRestoreEnabled = BackgroundAgent.isEnabled(autoRestoreLabel)
    @Published var openAtLogin = SMAppService.mainApp.status == .enabled

    private var directoryWatcher: DispatchSourceFileSystemObject?
    private var watcherDebounceWorkItem: DispatchWorkItem?
    private var statusRefreshTask: Task<Void, Never>?
    private var needsAnotherStatusRefresh = false
    private var restoreWindow: NSWindow?

    private func withBusy<T>(_ body: () async -> T) async -> T {
        busyCount += 1
        defer { busyCount -= 1 }
        return await body()
    }

    var pendingCount: Int { plan?.items.filter { $0.action == "run" }.count ?? 0 }
    var closedCount: Int { plan?.items.filter { $0.reason == "closed" }.count ?? 0 }
    var failedCount: Int { plan?.items.filter { $0.reason == "failed" }.count ?? 0 }

    private init() {
        if CommandLine.arguments.contains("--unregister") {
            // The uninstaller calls the installed binary so ServiceManagement sees the right bundle.
            for service in [BackgroundAgent.service(autoRestoreLabel), BackgroundAgent.service(autoSaveLabel), SMAppService.mainApp] {
                if service.status == .enabled || service.status == .requiresApproval {
                    do { try service.unregister() }
                    catch { fputs("Could not remove login registration. Retry from the logged-in user account.\n", stderr); exit(1) }
                }
            }
            exit(0)
        }
        Task { await start() }
    }

    private func start() async {
        firstLaunchSetup()
        adoptLegacyAgents()
        keepLoginItemRegistered()
        watchStateDirectory()
        await openRexIfClosed()
        await refreshStatus()
        guard shouldOfferRestoreAtLaunch() else { return }
        // Restore at Login is bringing the panes back: don't race it with a second restore.
        // Offer what is left once it has finished (or after 12 minutes, if it never does).
        if autoRestoreEnabled, !autoRestoreSettled {
            waitingForAutoRestore = true
            lastMessage = "Restore at Login is bringing your panes back…"
            scheduleAutoRestoreFallback(after: autoRestoreGiveUpSeconds)
            scheduleAutoRestoreStartCheck()
            // The login restore may have finished between the first status read and now.
            await refreshStatus()
            return
        }
        await offerRestoreIfAnythingLeft()
    }

    /// The login restore has finished (restored, gave up, or found nothing) and no restore runs.
    /// An older CLI reports none of this: then don't wait at all.
    private var autoRestoreSettled: Bool {
        guard let status else { return false }
        guard status.restoredThisBoot != nil, status.autoRestoreFinished != nil else { return true }
        return status.restoreRunning != true && (status.restoredThisBoot == true || status.autoRestoreFinished == true)
    }

    /// The login agent can be registered yet never run: if it hasn't started within 2 minutes of
    /// launch, stop waiting for it.
    private func scheduleAutoRestoreStartCheck() {
        DispatchQueue.main.asyncAfter(deadline: .now() + autoRestoreStartGraceSeconds) { [weak self] in
            Task { @MainActor in
                guard let self, self.waitingForAutoRestore else { return }
                await self.refreshStatus()
                guard self.waitingForAutoRestore, self.status?.autoRestoreStarted != true, self.status?.restoreRunning != true else { return }
                // Under heavy load launchd may start the job late: keep waiting while it runs or hasn't run yet.
                let label = autoRestoreLabel
                let pending = await Task.detached { BackgroundAgent.isRunningOrPending(label) }.value
                if pending {
                    self.scheduleAutoRestoreStartCheck()
                    return
                }
                await self.finishWaitingForAutoRestore()
            }
        }
    }

    /// If the login restore never reports back, offer Resume anyway; never while a restore runs.
    private func scheduleAutoRestoreFallback(after seconds: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            Task { @MainActor in
                guard let self, self.waitingForAutoRestore else { return }
                await self.refreshStatus()
                guard self.waitingForAutoRestore else { return }
                if self.status?.restoreRunning == true {
                    self.scheduleAutoRestoreFallback(after: 120)
                    return
                }
                await self.finishWaitingForAutoRestore()
            }
        }
    }

    private func offerRestoreIfAnythingLeft() async {
        // A manual preview takes precedence over the launch-time suggestion.
        guard restoreWindow == nil else { return }
        await loadPlan(.login)
        guard restoreWindow == nil else { return }
        // Rex may have brought every conversation back itself: then there is nothing to ask.
        guard pendingCount > 0 || failedCount > 0 || planError != nil else { return }
        presentRestoreWindow()
    }

    private func finishWaitingForAutoRestore() async {
        guard waitingForAutoRestore else { return }
        waitingForAutoRestore = false
        lastMessage = nil
        await offerRestoreIfAnythingLeft()
    }

    /// Auto-save and Open at Login default to on the first time the app runs.
    private func firstLaunchSetup() {
        let key = "didFirstLaunchSetup"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        setAutoSave(true)
        setOpenAtLogin(true)
    }

    /// Older installs wrote loose plists to ~/Library/LaunchAgents, which System Settings lists
    /// as anonymous "rexrenew-run" items. Move each one that is on into this app.
    /// `install.sh --auto-restore` asks for auto-restore through the wantsAutoRestore default.
    private func adoptLegacyAgents() {
        // Right after the loose copy goes, status can still read .enabled from its old record,
        // so register by what the user asked for, not by status.
        if BackgroundAgent.removeLegacy(autoSaveLabel) { setAutoSave(true) }
        let legacyRestore = BackgroundAgent.removeLegacy(autoRestoreLabel)
        if legacyRestore || (UserDefaults.standard.bool(forKey: autoRestoreKey) && !BackgroundAgent.wanted(autoRestoreLabel)) {
            setAutoRestore(true)
        }
    }

    /// A rebuild re-signs the app, which can drop its login item and agents; register them again if wanted.
    private func keepLoginItemRegistered() {
        if UserDefaults.standard.bool(forKey: openAtLoginKey), SMAppService.mainApp.status != .enabled {
            try? SMAppService.mainApp.register()
            openAtLogin = SMAppService.mainApp.status == .enabled
        }
        // Status alone can't be trusted: a new build (new ad-hoc signature) leaves launchd unable
        // to spawn the old registration (EX_CONFIG), and a register right after a loose copy was
        // removed can read .enabled without loading. Re-register on a new build or when launchd
        // doesn't have the job.
        let build = Bundle.main.object(forInfoDictionaryKey: "RexrenewBuild") as? String ?? ""
        let previousBuild = UserDefaults.standard.string(forKey: "registeredBuild")
        let upgradedBuild = previousBuild != nil && previousBuild != build
        for label in [autoSaveLabel, autoRestoreLabel] where BackgroundAgent.wanted(label) {
            guard upgradedBuild || !BackgroundAgent.isLoaded(label) else { continue }
            BackgroundAgent.set(label, false)
            BackgroundAgent.set(label, true)
            if !BackgroundAgent.isLoaded(label) {
                BackgroundAgent.log.error("\(label, privacy: .public) still not loaded after registering")
                lastMessage = "Background saving is off: open Login Items and allow Rexrenew"
            }
        }
        UserDefaults.standard.set(build, forKey: "registeredBuild")
        autoSaveEnabled = BackgroundAgent.isEnabled(autoSaveLabel)
        autoRestoreEnabled = BackgroundAgent.isEnabled(autoRestoreLabel)
    }

    /// After a reboot, offer the restore when a checkpoint from before the boot exists.
    private func shouldOfferRestoreAtLaunch() -> Bool {
        guard let status, let boot = parseDate(status.bootTime), let saved = parseDate(status.restoreSavedAt) else { return false }
        return saved < boot && Date().timeIntervalSince(boot) < autoOpenWithinSecondsOfBoot
    }

    /// Refresh the menu whenever a save writes into the checkpoint folder.
    private func watchStateDirectory() {
        try? FileManager.default.createDirectory(atPath: stateDir, withIntermediateDirectories: true)
        let descriptor = open(stateDir, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in self?.scheduleWatchedStatusRefresh() }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        directoryWatcher = source
    }

    private func scheduleWatchedStatusRefresh() {
        watcherDebounceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.watcherDebounceWorkItem = nil
            self?.triggerCoalescedStatusRefresh()
        }
        watcherDebounceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func triggerCoalescedStatusRefresh() {
        if statusRefreshTask != nil {
            needsAnotherStatusRefresh = true
            return
        }
        statusRefreshTask = Task { [weak self] in
            guard let self else { return }
            repeat {
                self.needsAnotherStatusRefresh = false
                await self.refreshStatus()
            } while self.needsAnotherStatusRefresh
            self.statusRefreshTask = nil
        }
    }

    var isRexRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: rexBundleID).isEmpty }

    /// Opens Rex.app when it is not running, and waits until its server answers.
    /// - Parameter bringToFront: true shows Rex; false opens it behind the restore window.
    func openRexIfClosed(bringToFront: Bool = false) async {
        if isRexRunning {
            if bringToFront { NSRunningApplication.runningApplications(withBundleIdentifier: rexBundleID).first?.activate() }
            // At login Rex can be open seconds before its server answers.
            _ = await waitForRexServer()
            return
        }
        guard let rexURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: rexBundleID) else {
            lastMessage = "Rex.app is not installed"
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = bringToFront
        lastMessage = "Opening Rex…"
        do {
            _ = try await NSWorkspace.shared.openApplication(at: rexURL, configuration: configuration)
        } catch {
            lastMessage = "Could not open Rex: \(error.localizedDescription)"
            return
        }
        lastMessage = await waitForRexServer() ? "Opened Rex" : "Rex is open but its server is not answering yet"
    }

    /// Rex has no "server ready" event, so try a cheap command a bounded number of times (20 s at most).
    private func waitForRexServer() async -> Bool {
        for _ in 0..<rexServerWaitAttempts {
            if await runProcess(rexCLIPath, ["--autostart=false", "ls", "--json"]).code == 0 { return true }
            try? await Task.sleep(nanoseconds: rexServerWaitIntervalNanoseconds)
        }
        return false
    }

    func refreshStatus() async {
        // Overlapping refreshes (launch + folder watcher) can finish out of order. Apply a result
        // unless a newer one was already applied, so the first answer is never thrown away.
        statusGeneration += 1
        let generation = statusGeneration
        let result = await runCheckpointJSON(CheckpointStatus.self, ["status"])
        guard generation > appliedStatusGeneration else { return }
        switch result {
        case .success(let value):
            status = value
            appliedStatusGeneration = generation
        case .failure(let error):
            lastMessage = error.localizedDescription
        }
        if waitingForAutoRestore, autoRestoreSettled {
            await finishWaitingForAutoRestore()
        }
    }

    private func finishMutation() {
        mutatingOperationInFlight = false
        if manualOpenPending {
            manualOpenPending = false
            if restoreWindow?.isVisible == true { showRestoreWindow() }
        }
    }

    func saveNow(force: Bool = false) async {
        guard !mutatingOperationInFlight else { return }
        mutatingOperationInFlight = true
        defer { finishMutation() }
        await withBusy {
            let result = await runProcess(runnerPath, force ? ["save", "--force"] : ["save"])
            let text = result.code == 0
                ? result.stdout
                : (result.stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? result.stdout : result.stderr)
            let lastLine = text.split(separator: "\n").last.map(String.init) ?? ""
            lastMessage = result.code == 0 ? (lastLine.hasPrefix("Unchanged") ? "No changes since the last save" : "Saved") : lastLine
            await refreshStatus()
        }
    }

    func loadPlan(_ requested: CheckpointSelection? = nil) async {
        let previousFile = plan?.file
        if let requested { selection = requested }
        planGeneration += 1
        let generation = planGeneration
        plan = nil
        planError = nil
        await withBusy {
            let history = await runCheckpointJSON([CheckpointSummary].self, ["checkpoints"])
            guard generation == planGeneration else { return }
            switch history {
            case .success(let entries): checkpoints = entries
            case .failure(let error):
                checkpoints = []
                planError = error.localizedDescription
                return
            }
            let pinned = await runCheckpointJSON([CheckpointSummary].self, ["checkpoints", "--pinned"])
            guard generation == planGeneration else { return }
            switch pinned {
            case .success(let entries): pins = entries
            case .failure(let error): pins = []; lastMessage = error.localizedDescription
            }
            var arguments = ["restore", "--include-shells"]
            switch selection {
            case .latest:
                guard let newest = checkpoints.first else {
                    planError = "No checkpoints yet. Choose Save Now in the menu bar to create one."
                    return
                }
                arguments.append(newest.file)
            case .saved(let file): arguments.append(file)
            case .login: break // Keep the CLI's pre-boot recovery default.
            }
            let result = await runCheckpointJSON(RestoreResult.self, arguments)
            guard generation == planGeneration else { return }
            switch result {
            case .success(let value):
                if previousFile != value.file || requested != nil {
                    outline = OutlineSelection(value.items)
                } else {
                    outline.selected.formIntersection(outline.eligible(value.items))
                }
                plan = value
                planError = nil
            case .failure(let error):
                plan = nil
                planError = error.localizedDescription
            }
        }
    }

    func changePin() {
        guard !isBusy, let current = plan else { return }
        let alert = NSAlert()
        let name = NSTextField(frame: NSRect(x: 0, y: 0, width: 290, height: 24))
        let removing = currentPin?.name
        if let removing {
            alert.messageText = "Unpin “\(removing)”?"
            alert.informativeText = "This removes the permanent copy. Regular checkpoint history is unchanged."
            alert.addButton(withTitle: "Unpin")
        } else {
            alert.messageText = "Pin this checkpoint"
            alert.informativeText = "Keep the entire checkpoint until you unpin it, including panes outside the current selection."
            name.placeholderString = "Before update"
            alert.accessoryView = name
            alert.window.initialFirstResponder = name
            alert.addButton(withTitle: "Pin")
        }
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let title = removing ?? name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { lastMessage = "Enter a checkpoint name."; return }
        Task {
            guard !isBusy, plan?.file == current.file else { return }
            await withBusy {
                let args = removing == nil ? ["pin", title, current.file] : ["unpin", title]
                switch await runCheckpointJSON([String:String].self, args) {
                case .success(let result):
                    lastMessage = removing == nil ? "Pinned \(title)" : "Unpinned \(title)"
                    if let file = result["file"] { await loadPlan(.saved(file)) }
                    else { await loadPlan(.latest) }
                case .failure(let error): lastMessage = error.localizedDescription
                }
            }
        }
    }

    func applyRestore() async {
        let targets = chosen
        guard !isBusy, !mutatingOperationInFlight, let preview = plan, !targets.isEmpty else { return }
        let review = targets.filter(\.needsReview)
        if !review.isEmpty {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Run commands without a verified conversation?"
            let examples = review.prefix(4).map { "\($0.sessionLabel) › \($0.windowLabel) · \($0.program)" }.joined(separator: "\n")
            let more = review.count > 4 ? "\nAnd \(review.count - 4) more" : ""
            alert.informativeText = "These programs may start fresh or continue a different conversation.\n\n" + examples + more
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Run Selected")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        let blocks = targets.compactMap(\.blockId).map { "--block=" + $0 }
        guard blocks.count == targets.count else { return }
        let reopenClosed = targets.contains { $0.reason == "closed" }
        let args = ["restore", preview.file, "--apply", "--saved-at=" + preview.savedAt] + blocks
            + (reopenClosed ? ["--reopen-closed"] : [])
        mutatingOperationInFlight = true
        defer { finishMutation() }
        // Discard any pre-apply loadPlan() still in flight; this method reloads the plan on completion.
        planGeneration += 1
        await withBusy {
            await openRexIfClosed()
            switch await runCheckpointJSON(RestoreResult.self, args) {
            case .success(let value):
                let resumed = value.items.filter { $0.action == "run" }.count
                let failures = value.items.filter { $0.reason == "failed" }
                if let first = failures.first {
                    lastMessage = "Sent \(resumed), failed \(failures.count). \(first.windowLabel) — \(first.detail)"
                } else {
                    lastMessage = "Resumed \(resumed) pane\(resumed == 1 ? "" : "s")"
                    await openRexIfClosed(bringToFront: true)
                }
            case .failure(let error):
                // lastMessage, not planError: the plan reload below would clear planError at once.
                lastMessage = error.localizedDescription
            }
            await loadPlan()
        }
    }

    func setAutoSave(_ enabled: Bool) {
        autoSaveEnabled = setAgent(autoSaveLabel, enabled, name: "Auto-save")
    }

    func setAutoRestore(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: autoRestoreKey)
        autoRestoreEnabled = setAgent(autoRestoreLabel, enabled, name: "Restore at Login")
    }

    private func setAgent(_ label: String, _ enabled: Bool, name: String) -> Bool {
        BackgroundAgent.setWanted(label, enabled)
        try? FileManager.default.createDirectory(atPath: stateDir, withIntermediateDirectories: true)
        if let error = BackgroundAgent.set(label, enabled) { lastMessage = "\(name): \(error)" }
        return BackgroundAgent.isEnabled(label)
    }

    func setOpenAtLogin(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: openAtLoginKey)
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            lastMessage = "Open at Login: \(error.localizedDescription)"
        }
        openAtLogin = SMAppService.mainApp.status == .enabled
    }

    func showSection(_ section: SectionChoice) {
        presentRestoreWindow()
        navigate(section)
    }

    func showRestoreWindow() {
        sectionGeneration += 1
        loadingSection = nil
        section = .restore
        planGeneration += 1
        plan = nil
        planError = nil
        presentRestoreWindow()
        guard !mutatingOperationInFlight else {
            manualOpenPending = true
            return
        }
        Task {
            await withBusy {
                await openRexIfClosed()
                guard !mutatingOperationInFlight else { return }
                await loadPlan(.latest)
            }
        }
    }

    private func presentRestoreWindow() {
        if restoreWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 860, height: 640),
                styleMask: [.titled, .closable, .resizable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            window.title = "Rexrenew"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: RestoreView().environmentObject(self))
            window.center()
            restoreWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        restoreWindow?.makeKeyAndOrderFront(nil)
    }
}

// MARK: - Views

private struct RecoveryTools: View {
    @EnvironmentObject private var model: CheckpointModel
    var body: some View {
        HStack(spacing: 10) {
            if model.section == .history {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Project, tab, folder, date or conversation ID", text: $model.historyQuery)
                    .textFieldStyle(.roundedBorder).onSubmit { search() }
                Button("Search all saves") { search() }
                    .disabled(model.historyQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } else {
                Text(model.section == .machines ? "Connected Rex hosts" : "Before you restart").font(.title3.bold())
                Spacer()
                if model.section == .readiness {
                    Button("Save and recheck") {
                        Task {
                            await model.saveNow()
                            await model.reloadSection(.readiness)
                        }
                    }.disabled(model.isBusy || model.loadingSection != nil)
                }
                Button("Refresh") { Task { await model.reloadSection(model.section) } }
                    .disabled(model.loadingSection != nil)
            }
        }
        if let error = model.sectionError {
            Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red).textSelection(.enabled)
        }
        if let loading = model.loadingSection {
            Spacer()
            ProgressView(loading == .machines ? "Reading host reports…" : loading == .readiness ? "Checking live conversations…" : "Searching saves…")
            Spacer()
        } else {
            switch model.section {
            case .readiness: if let check = model.preflight { readiness(check) }
            case .machines: fleet
            case .history: history
            case .restore: EmptyView()
            }
        }
    }

    private func search() { Task { await model.reloadSection(.history) } }

    private func status(_ text: String, _ ok: Bool, neutral: Bool = false) -> some View {
        Label(text, systemImage: neutral ? "minus.circle" : ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .font(.callout.weight(.medium)).foregroundStyle(neutral ? Color.secondary : ok ? .green : .orange)
    }

    @ViewBuilder private func readiness(_ report: Preflight) -> some View {
        HStack {
            status("\(report.ready) ready", true)
            status("\(report.review) need attention", report.review == 0)
            Text("\(report.excluded) excluded").foregroundStyle(.secondary)
            Spacer()
            Text("Checked \(describe(parseDate(report.checkedAt)))").foregroundStyle(.secondary)
        }
        if report.held {
            status("Save held. Check the last good snapshot before you restart.", false)
        }
        if !model.autoRestoreEnabled {
            Text("Restore at Login is off. Use Restore after signing in.").foregroundStyle(.orange)
        }
        if !model.autoSaveEnabled { Text("Auto-save is off. Save manually before restarting.").foregroundStyle(.orange) }
        if let note = model.lastMessage { Text(note).lineLimit(2).foregroundStyle(.secondary) }
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(report.prioritized) { item in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(item.session + " › " + item.tab).fontWeight(.medium).lineLimit(1)
                            Spacer()
                            Text(item.program).foregroundStyle(.secondary)
                            status(item.state.capitalized, item.state == "ready", neutral: item.state == "shell")
                        }
                        Text(item.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }.padding(12)
                    Divider()
                }
                if report.items.isEmpty { Text("No included terminal panes are open.").padding() }
            }
        }.background(.background, in: RoundedRectangle(cornerRadius: 9))
        Text("Ready checks the saved ID, program and folder. The agent still needs its conversation data and a valid login.")
            .font(.callout).foregroundStyle(.secondary)
    }

    @ViewBuilder private var history: some View {
        if model.searched.isEmpty {
            Spacer()
            Image(systemName: "clock.arrow.circlepath").font(.largeTitle).foregroundStyle(.secondary)
            Text("Find a workspace across all checkpoints and pins").font(.headline)
            Text("Try a session name, a project folder or a date like 2026-12-19.").foregroundStyle(.secondary)
            Spacer()
        } else {
            HStack {
                Text("\(countLabel(model.historyHits.count, "checkpoint")) matching “\(model.searched)”").lineLimit(1)
                Spacer()
                Text("Newest first").foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(model.historyHits) { hit in
                        HStack {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(hit.session + " › " + hit.tab).fontWeight(.medium).lineLimit(1)
                                Text("\(describe(parseDate(hit.savedAt))) · \(hit.program) · \(countLabel(hit.blocks.count, "pane"))")
                                    .font(.callout).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let name = hit.name { Label(name, systemImage: "pin.fill").lineLimit(1) }
                            Button("Preview") { Task { await model.previewHit(hit) } }.disabled(model.isBusy)
                        }.padding(12)
                        Divider()
                    }
                    if model.historyHits.isEmpty { Text("Try fewer terms or a different date.").padding() }
                }
            }.background(.background, in: RoundedRectangle(cornerRadius: 9))
            Text("Preview opens the saved layout with only matching eligible panes selected.").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var fleet: some View {
        Text("Each host shares counts and save times. Checks older than 35 minutes are marked stale.").foregroundStyle(.secondary)
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(model.hosts) { host in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(host.label).fontWeight(.semibold)
                            if let count = host.sessions { Text(countLabel(count,"session")).foregroundStyle(.secondary) }
                            Spacer()
                            status(host.state, host.state == "Current")
                        }
                        if let panes = host.panes, let verified = host.verified, let review = host.review {
                            Text("\(panes) panes · \(verified) verified · \(review) for review")
                            Text("Saved \(describe(parseDate(host.savedAt))) · Checked \(describe(parseDate(host.checkedAt)))")
                                .foregroundStyle(.secondary)
                        }
                        Text(host.advice).font(.callout).foregroundStyle(.secondary)
                    }.padding(12)
                    Divider()
                }
            }
        }.background(.background, in: RoundedRectangle(cornerRadius: 9))
        Text("Run recovery on the affected Mac. This dashboard never sends a resume command.").foregroundStyle(.secondary)
    }
}

struct RestoreView: View {
    @EnvironmentObject private var model: CheckpointModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Workspace", selection: Binding(get: { model.section }, set: { model.navigate($0) })) {
                ForEach(SectionChoice.allCases, id: \.self) { section in
                    Text(section.rawValue).tag(section)
                }
            }.pickerStyle(.segmented).labelsHidden()
            if model.section != .restore {
                RecoveryTools()
                if model.sectionError != nil { Spacer() }
            } else {
            header
            if model.status?.shutdownFallback == true, model.status?.restoreFile == model.plan?.file {
                Label("The last save before reboot contained only shells. Showing the previous conversations in those panes.", systemImage: "clock.arrow.circlepath")
                    .foregroundStyle(.orange).font(.callout)
            }
            if let error = model.planError {
                Text(error).foregroundStyle(.red).textSelection(.enabled)
            }
            if let plan = model.plan {
                SessionOutline(plan: plan)
                    .disabled(model.isBusy)
                    .id(plan.file)
            } else {
                Spacer()
            }
            footer
            }
        }
        .padding(16)
        .frame(minWidth: 680, minHeight: 460)
    }

    private var recoveryCheckpoint: CheckpointSummary? {
        model.checkpoints.first { $0.file == model.status?.restoreFile && $0.beforeBoot }
            ?? model.checkpoints.first { $0.beforeBoot }
    }

    private var checkpointTitle: String {
        guard let plan = model.plan else { return model.isBusy ? "Loading checkpoints…" : "Choose a checkpoint" }
        if let pin = model.currentPin { return (pin.name ?? "Pinned") + " · " + pin.label }
        guard let entry = model.checkpoints.first(where: { $0.file == plan.file }) else {
            return "Checkpoint from \(describe(parseDate(plan.savedAt)))"
        }
        if entry.file == model.checkpoints.first?.file { return "Latest · \(entry.label)" }
        if entry.file == recoveryCheckpoint?.file { return "Before reboot · \(entry.label)" }
        return entry.label
    }

    private func choice(_ entry: CheckpointSummary, prefix: String = "") -> some View {
        Button {
            Task { await model.loadPlan(entry.file == model.checkpoints.first?.file ? .latest : .saved(entry.file)) }
        } label: {
            if entry.file == model.plan?.file {
                Label(prefix + entry.label, systemImage: "checkmark")
            } else {
                Text(prefix + entry.label)
            }
        }
    }

    private var checkpointMenu: some View {
        let newest = model.checkpoints.first
        let recovery = recoveryCheckpoint
        let others = model.checkpoints.filter { $0.file != newest?.file && $0.file != recovery?.file }
        let days = Dictionary(grouping: others.dropFirst(5), by: \.day)
        return Menu {
            if let newest { choice(newest, prefix: "Latest · ") }
            if let recovery, recovery.file != newest?.file { choice(recovery, prefix: "Before reboot · ") }
            if !model.pins.isEmpty {
                Section("Pinned") {
                    ForEach(model.pins) { pin in choice(pin, prefix: (pin.name ?? "") + " · ") }
                }
            }
            if !others.isEmpty {
                Divider()
                ForEach(others.prefix(5)) { choice($0) }
            }
            if !days.isEmpty {
                Divider()
                ForEach(days.keys.sorted(by: >), id: \.self) { day in
                    Menu("More from \(day.formatted(.dateTime.month(.wide).day()))") {
                        ForEach(days[day] ?? []) { choice($0) }
                    }
                }
            }
        } label: {
            Text(checkpointTitle).font(.headline)
        }
        .lineLimit(1)
        .disabled(model.isBusy || (model.checkpoints.isEmpty && model.pins.isEmpty))
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "clock.arrow.circlepath").font(.title2).foregroundStyle(Color.accentColor)
            checkpointMenu
            Button { model.changePin() } label: {
                Image(systemName: model.currentPin == nil ? "pin" : "pin.fill")
            }
            .help(model.currentPin == nil ? "Pin entire checkpoint" : "Unpin checkpoint")
            .disabled(model.isBusy || model.plan == nil)
            Spacer()
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Find session, tab or agent", text: $model.outline.query).textFieldStyle(.plain)
                if !model.outline.query.isEmpty {
                    Button { model.outline.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("Clear search")
                }
            }
            .padding(6).frame(width: 220)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 7))
        }
    }

    private var footer: some View {
        let chosen = model.chosen
        let closed = chosen.filter { $0.reason == "closed" }.count
        return HStack {
            if let message = model.lastMessage {
                Text(message).lineLimit(2).foregroundStyle(.secondary).help(message)
            } else if closed > 0 {
                Text("Includes \(closed) previously closed").foregroundStyle(.orange)
            } else {
                Text(model.outline.query.isEmpty ? "Choose panes to resume" : "Only matching panes will resume")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if model.isBusy { ProgressView().controlSize(.small) }
            Button("Refresh") { Task { await model.loadPlan() } }.disabled(model.isBusy)
            Button(chosen.isEmpty ? "Resume Selected" : "Resume \(countLabel(chosen.count, "pane"))") {
                Task { await model.applyRestore() }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(model.isBusy || chosen.isEmpty)
        }
    }
}

private struct Pick: View {
    @EnvironmentObject private var model: CheckpointModel
    let items: [PlanItem]
    let label: String

    var body: some View {
        let ids = model.outline.eligible(items)
        let count = ids.intersection(model.outline.selected).count
        let symbol = count == 0 ? "square" : count == ids.count ? "checkmark.square.fill" : "minus.square.fill"
        return Button { model.outline.toggle(items) } label: {
            Image(systemName: symbol).font(.system(size: 15))
                .foregroundStyle(count == 0 ? Color.secondary : Color.accentColor)
                .frame(width: 18, height: 20)
        }
        .buttonStyle(.plain)
        .opacity(ids.isEmpty ? 0 : 1)
        .disabled(ids.isEmpty)
        .accessibilityLabel("Select \(label)")
        .accessibilityValue("\(count) of \(ids.count)")
        .help("Select or clear \(label)")
    }
}

private func countLabel(_ count: Int, _ noun: String) -> String {
    "\(count) \(noun)\(count == 1 ? "" : "s")"
}

private struct SessionOutline: View {
    let plan: RestoreResult
    @EnvironmentObject private var model: CheckpointModel
    private var collapsed: Set<String> { model.outline.collapsed }

    var body: some View {
        let items = model.outline.visible(plan.items)
        let sessions = SavedSession.group(items)
        let tabs = sessions.reduce(0) { $0 + $1.tabs.count }
        VStack(spacing: 0) {
            HStack {
                Pick(items: items, label: "all visible panes")
                Text("\(countLabel(sessions.count, "session")) · \(countLabel(tabs, "tab")) · \(countLabel(items.count, "pane"))")
                    .fontWeight(.medium)
                Spacer()
                Button(collapsed.isEmpty ? "Collapse All" : "Expand All") {
                    model.outline.collapsed = collapsed.isEmpty ? Set(sessions.map(\.id)) : []
                }
                .buttonStyle(.link)
            }
            .padding(.bottom, 9)

            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                    if sessions.isEmpty {
                        ContentUnavailableView("No matching panes", systemImage: "magnifyingglass")
                    }
                    ForEach(sessions) { session in
                        Section {
                            if !collapsed.contains(session.id) {
                                ForEach(session.tabs) { tab in
                                    TabRow(tab: tab)
                                    Divider().padding(.leading, 38)
                                }
                            }
                        } header: {
                            sessionHeader(session)
                        }
                    }
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))
        }
    }

    private func sessionHeader(_ session: SavedSession) -> some View {
        let hidden = collapsed.contains(session.id)
        let panes = session.tabs.flatMap(\.panes)
        let failures = panes.filter { $0.reason == "failed" }.count
        let pending = model.outline.chosen(panes).count
        return HStack(spacing: 8) {
            Pick(items: panes, label: session.name)
            Button {
                if hidden { model.outline.collapsed.remove(session.id) } else { model.outline.collapsed.insert(session.id) }
            } label: {
                HStack(spacing: 9) {
                    Chevron(expanded: !hidden)
                    Text(session.name).font(.headline).lineLimit(1).help(session.name)
                    Text(countLabel(session.tabs.count, "tab")).foregroundStyle(.secondary)
                    Spacer()
                    if failures > 0 {
                        Text("\(failures) failed").foregroundStyle(.red)
                    }
                    if pending > 0 {
                        Text("\(pending) selected").foregroundStyle(Color.accentColor)
                    }
                }
                .frame(height: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(hidden ? "Collapsed" : "Expanded")
        }
        .padding(.horizontal, 12)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .bottom) { Divider() }
    }
}

private struct Chevron: View {
    let expanded: Bool

    var body: some View {
        Image(systemName: expanded ? "chevron.down" : "chevron.right")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.secondary)
            .frame(width: 12)
            .accessibilityHidden(true)
    }
}

private struct TabRow: View {
    let tab: SavedTab

    var body: some View {
        if tab.panes.count == 1 {
            PaneRow(title: tab.title, item: tab.panes[0])
        } else {
            HStack(spacing: 8) {
                Pick(items: tab.panes, label: tab.title)
                Image(systemName: "rectangle.split.2x1").foregroundStyle(.secondary)
                Text(tab.title).fontWeight(.medium).lineLimit(1).help(tab.title)
                Text(countLabel(tab.panes.count, "pane")).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.leading, 34)
            .padding(.top, 8)
            ForEach(Array(tab.panes.enumerated()), id: \.element.id) { index, item in
                let label = item.windowLabel
                PaneRow(title: label.isEmpty || label == tab.title ? "Pane \(index + 1)" : label, item: item)
                    .padding(.leading, 21)
            }
        }
    }
}

private struct PaneRow: View {
    let title: String
    let item: PlanItem
    @EnvironmentObject private var model: CheckpointModel
    private var expanded: Bool { model.outline.expanded.contains(item.id) }
    private var checked: Bool { item.blockId.map(model.outline.selected.contains) == true }

    private var status: (label: String, icon: String, color: Color) {
        if item.action == "run" {
            if item.needsReview { return ("Review", "exclamationmark.triangle", .orange) }
            return checked ? ("Will resume", "play.circle.fill", .accentColor) : ("Available", "play.circle", .secondary)
        }
        if item.source == "shell" { return ("Shell only", "terminal", .secondary) }
        switch item.reason {
        case "failed": return ("Failed", "exclamationmark.circle", .red)
        case "closed": return checked ? ("Will reopen", "arrow.uturn.left", .orange) : ("Closed", "minus.circle", .secondary)
        case "open": return ("Already open", "checkmark.circle", .green)
        case "running": return ("Running", "checkmark.circle", .green)
        case "resumed": return ("Resumed", "checkmark.circle", .green)
        case "busy": return ("Busy", "pause.circle", .orange)
        default: return ("Skipped", "minus.circle", .secondary)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Pick(items: [item], label: title)
                Button {
                    if expanded { model.outline.expanded.remove(item.id) } else { model.outline.expanded.insert(item.id) }
                } label: {
                    HStack(spacing: 9) {
                        Chevron(expanded: expanded)
                        Text(title).lineLimit(1).truncationMode(.tail).help(title)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(item.program).foregroundStyle(.secondary).lineLimit(1)
                            .frame(width: 104, alignment: .leading)
                        HStack(spacing: 6) {
                            Image(systemName: status.icon).foregroundStyle(status.color)
                            Text(status.label)
                        }
                        .frame(width: 112, alignment: .leading)
                    }
                    .frame(minHeight: 22)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                .help(item.detail)
            }
            if item.reason == "failed" || expanded || (item.action == "skip" && item.reason == nil && item.source != "shell") {
                Text(item.detail)
                    .font(.callout)
                    .foregroundStyle(item.reason == "failed" ? Color.red : Color.secondary)
                    .textSelection(.enabled)
                    .padding(.leading, 21)
            }
            if let note = item.note {
                Text(note).font(.callout).foregroundStyle(.orange).padding(.leading, 21)
            }
            if expanded && !item.command.isEmpty {
                Text(item.command)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
                    .padding(.leading, 21)
            }
        }
        .padding(.leading, 34)
        .padding(.trailing, 14)
        .padding(.vertical, 5)
    }
}

struct MenuContent: View {
    @EnvironmentObject private var model: CheckpointModel

    var body: some View {
        let saved = parseDate(model.status?.latestSavedAt)
        Text("Last saved \(describe(saved)) · \(model.status?.latestPanes ?? 0) panes")
        if let status = model.status, let verified = status.verifiedChats, let review = status.reviewNeeded {
            Text("\(verified) verified · \(review) for review")
        }
        if let message = model.lastMessage { Text(message) }
        if model.status?.saveHeld != nil {
            Text("Save held: most agent panes are gone. Restore them, or save anyway.")
            Button("Save Anyway") { Task { await model.saveNow(force: true) } }
                .disabled(model.isBusy)
        }
        Divider()
        Button("Save Now") { Task { await model.saveNow() } }
            .keyboardShortcut("s")
            .disabled(model.isBusy)
        Button("Restore Panes…") { model.showRestoreWindow() }
            .keyboardShortcut("r")
        Button("Check Recovery Readiness…") { model.showSection(.readiness) }
        Button("Search Checkpoints…") { model.showSection(.history) }
        Button("Connected Macs…") { model.showSection(.machines) }
        Button("Open Rex") { Task { await model.openRexIfClosed(bringToFront: true) } }
            .keyboardShortcut("o")
        Divider()
        Toggle("Auto-save Every 15 Minutes", isOn: Binding(get: { model.autoSaveEnabled }, set: { model.setAutoSave($0) }))
        Toggle("Restore at Login", isOn: Binding(get: { model.autoRestoreEnabled }, set: { model.setAutoRestore($0) }))
        Toggle("Open at Login", isOn: Binding(get: { model.openAtLogin }, set: { model.setOpenAtLogin($0) }))
        Button("Show Checkpoints in Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: stateDir)) }
        Divider()
        // The schedules are launchd agents, not this process: quitting leaves them running.
        if model.autoSaveEnabled || model.autoRestoreEnabled {
            Text("Saving and restore keep running after you quit")
        }
        Button("Quit Rexrenew") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

/// Clicking the Dock icon opens the restore window (and Rex, if it is closed).
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Task { @MainActor in CheckpointModel.shared.showRestoreWindow() }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct RexrenewApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ObservedObject private var model = CheckpointModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuContent().environmentObject(model)
        } label: {
            if let icon = customMenuBarIcon {
                Image(nsImage: icon)
            } else {
                Image(systemName: fallbackMenuBarSymbol)
            }
        }
    }
}
