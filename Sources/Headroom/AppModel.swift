import Foundation
import SwiftUI
import HeadroomCore

enum ScanState: Equatable {
    case idle
    case scanning(String, Double?)
    case done(Date)
    case failed(String)

    var isScanning: Bool { if case .scanning = self { return true }; return false }
}

struct PendingCleanup: Identifiable {
    let id = UUID()
    var section: SectionID
    var items: [CleanupItem]
}

struct PendingDrop: Identifiable {
    let id = UUID()
    var server: DatabaseServer
    var database: DatabaseInfo
}

enum Prefs {
    static let rootsKey = "scanRoots"
    static let inactiveDaysKey = "inactiveDays"
    static let appearanceKey = "appearance"
    static let reminderKey = "weeklyReminder"
    static let reminderWeekdayKey = "reminderWeekday"
    static let reminderHourKey = "reminderHour"
    static let lowSpaceKey = "lowSpaceAlertGB"
    static let showMenuBarKey = "showMenuBar"

    static var defaultRoots: [String] { [NSHomeDirectory() + "/Projects"] }

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            rootsKey: defaultRoots.joined(separator: "\n"),
            inactiveDaysKey: 90,
            appearanceKey: "system",
            reminderKey: true,
            reminderWeekdayKey: 2,
            reminderHourKey: 10,
            lowSpaceKey: 30,
            showMenuBarKey: true,
        ])
    }

    static var roots: [String] {
        get {
            // HEADROOM_ROOTS (colon-separated) overrides the saved folders for this run only (testing on fixtures).
            if let env = ProcessInfo.processInfo.environment["HEADROOM_ROOTS"] { return env.split(separator: ":").map(String.init) }
            return (UserDefaults.standard.string(forKey: rootsKey) ?? "").split(separator: "\n").map(String.init).filter { !$0.isEmpty }
        }
        set { UserDefaults.standard.set(newValue.joined(separator: "\n"), forKey: rootsKey) }
    }
}

@Observable
@MainActor
final class AppModel {
    var selection: SectionID? = .overview
    var disk: DiskStatus?
    var reports: [SectionID: SectionReport] = [:]
    var servers: [DatabaseServer] = []
    var devEnv: DevEnvReport?
    var states: [SectionID: ScanState] = [:]
    var selected: [SectionID: Set<String>] = [:]

    var pendingCleanup: PendingCleanup?
    var pendingDrop: PendingDrop?
    var cleanupResults: [CleanResult]?
    var isCleaning = false
    var cleaningProgress: (Int, Int, String) = (0, 0, "")

    var quickFree: Int64 = 0
    var quickTotal: Int64 = 0
    var lastLowSpaceAlert: Date?

    private var tasks: [SectionID: Task<Void, Never>] = [:]
    private var timer: Timer?

    let isDemo = DemoData.isOn

    init() {
        Prefs.registerDefaults()
        // HEADROOM_ROOTS (colon-separated) overrides the project scan folders, for testing on throwaway fixtures.
        Safety.setUserRoots(Prefs.roots)
        if isDemo { DemoData.load(into: self); return }
        refreshQuickFree()
        timer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshQuickFree() }
        }
    }

    // MARK: Free space (menu bar)

    func refreshQuickFree() {
        guard let q = DiskOverview.quickFree() else { return }
        quickFree = q.free; quickTotal = q.total
        let threshold = Int64(UserDefaults.standard.integer(forKey: Prefs.lowSpaceKey)) * 1_000_000_000
        if threshold > 0, q.free < threshold, (lastLowSpaceAlert.map { Date().timeIntervalSince($0) > 6 * 3600 } ?? true) {
            lastLowSpaceAlert = Date()
            Scheduler.notifyLowSpace(free: q.free)
        }
    }

    // MARK: Scanning

    var isScanningAny: Bool { states.values.contains { $0.isScanning } }

    func state(_ s: SectionID) -> ScanState { states[s] ?? .idle }

    func scanAll() {
        for s in SectionID.allCases { scan(s) }
    }

    func cancelAll() {
        for s in SectionID.allCases { cancel(s) }
    }

    func cancel(_ s: SectionID) {
        tasks[s]?.cancel()
        tasks[s] = nil
        if state(s).isScanning { states[s] = reports[s] != nil || (s == .overview && disk != nil) ? .done(Date()) : .idle }
    }

    func scan(_ s: SectionID) {
        if isDemo { return }
        tasks[s]?.cancel()
        states[s] = .scanning("Starting…", nil)
        let progress: ProgressHandler = { [weak self] message, fraction in
            Task { @MainActor in
                guard let self, self.state(s).isScanning else { return }
                self.states[s] = .scanning(message, fraction)
            }
        }
        tasks[s] = Task { [weak self] in
            do {
                switch s {
                case .overview:
                    let d = await DiskOverview.scan()
                    try Task.checkCancellation()
                    self?.disk = d
                    self?.refreshQuickFree()
                case .databases:
                    let servers = await DatabaseScanner.scan(progress: progress)
                    try Task.checkCancellation()
                    self?.servers = servers
                case .devEnv:
                    let env = await DevEnvScanner.scan(progress: progress)
                    try Task.checkCancellation()
                    self?.devEnv = env
                default:
                    guard let scanner = self?.scanner(for: s) else { return }
                    let report = try await scanner.scan(progress: progress)
                    try Task.checkCancellation()
                    self?.reports[s] = report
                    // Drop selections that no longer exist.
                    let ids = Set(report.items.map(\.id))
                    self?.selected[s] = (self?.selected[s] ?? []).intersection(ids)
                }
                self?.states[s] = .done(Date())
            } catch is CancellationError {
                // cancel() already set the state
            } catch {
                self?.states[s] = .failed(error.localizedDescription)
            }
        }
    }

    func scanner(for s: SectionID) -> (any SectionScanner)? {
        switch s {
        case .caches: CacheScanner()
        case .projects: ProjectScanner(roots: Prefs.roots)
        case .xcode: XcodeScanner()
        case .android: AndroidScanner()
        case .docker: DockerScanner()
        case .aiData: AIDataScanner()
        default: nil
        }
    }

    // MARK: Totals

    func items(_ s: SectionID) -> [CleanupItem] {
        if s == .devEnv { return devEnv?.oldNodeVersions ?? [] }
        return reports[s]?.items ?? []
    }

    func reclaimable(_ s: SectionID) -> Int64 {
        switch s {
        case .databases: return servers.reduce(0) { $0 + $1.dataBytes }
        case .devEnv: return items(s).filter(\.isActionable).reduce(0) { $0 + $1.bytes }
        default: return items(s).filter { $0.action != nil }.reduce(0) { $0 + $1.bytes }
        }
    }

    var totalReclaimable: Int64 {
        SectionID.allCases.filter(\.isCleanable).reduce(0) { $0 + reclaimable($1) }
    }

    func selectedItems(_ s: SectionID) -> [CleanupItem] {
        let ids = selected[s] ?? []
        return items(s).filter { ids.contains($0.id) && $0.isActionable }
    }

    func toggle(_ item: CleanupItem) {
        guard item.isActionable else { return }
        var set = selected[item.section] ?? []
        if set.contains(item.id) { set.remove(item.id) } else { set.insert(item.id) }
        selected[item.section] = set
    }

    func setSelected(_ items: [CleanupItem], _ on: Bool, in s: SectionID) {
        var set = selected[s] ?? []
        for i in items where i.isActionable { if on { set.insert(i.id) } else { set.remove(i.id) } }
        selected[s] = set
    }

    // MARK: Cleaning

    func requestCleanup(_ s: SectionID, items: [CleanupItem]? = nil) {
        let list = (items ?? selectedItems(s)).filter(\.isActionable)
        guard !list.isEmpty else { return }
        cleanupResults = nil
        pendingCleanup = PendingCleanup(section: s, items: list)
    }

    func runCleanup(_ pending: PendingCleanup, options: CleanOptions) async {
        if isDemo {
            cleanupResults = pending.items.map { CleanResult(item: $0, succeeded: false, message: "Demo mode: nothing was changed.", freedEstimate: 0) }
            return
        }
        isCleaning = true
        cleaningProgress = (0, pending.items.count, "")
        let results = await Cleaner.shared.perform(pending.items, options: options) { done, total, title in
            Task { @MainActor in self.cleaningProgress = (done, total, title) }
        }
        isCleaning = false
        cleanupResults = results
        selected[pending.section] = []
        scan(pending.section)
        scan(.overview)
    }

    func runDrop(_ drop: PendingDrop, typed: String) async -> CleanResult? {
        guard let target = drop.database.dropTarget, !isDemo else { return nil }
        let item = CleanupItem(id: drop.server.id + "/" + drop.database.name, section: .databases,
                               title: "\(drop.database.name) on \(drop.server.name)", path: drop.server.dataDirectory,
                               bytes: drop.database.bytes, risk: .data, action: .dropDatabase(target))
        let results = await Cleaner.shared.perform([item], options: CleanOptions(typedConfirmation: typed))
        scan(.databases)
        scan(.overview)
        return results.first
    }
}
