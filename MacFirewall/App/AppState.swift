import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers

enum MenuBarDisplayMode: String, CaseIterable, Identifiable {
    case iconAndSpeed
    case iconOnly
    case compactSpeedOnly

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .iconAndSpeed: return "Shield Icon + Live Speed"
        case .iconOnly: return "Shield Icon Only"
        case .compactSpeedOnly: return "Live Speed Only"
        }
    }
}

enum SidebarSection: String, CaseIterable, Identifiable {
    case overview
    case applications
    case history
    case rules
    case activityLog
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .applications: return "Applications"
        case .history: return "Usage History"
        case .rules: return "Firewall Rules"
        case .activityLog: return "Activity Log"
        case .settings: return "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.67percent"
        case .applications: return "square.grid.2x2"
        case .history: return "chart.xyaxis.line"
        case .rules: return "shield.lefthalf.filled"
        case .activityLog: return "list.bullet.rectangle"
        case .settings: return "gearshape"
        }
    }
}

/// Central application coordinator connecting live network monitoring, SQLite usage history,
/// firewall rule management, and the NetworkExtension System Extension.
@MainActor
final class AppState: ObservableObject {
    // MARK: - Services
    let database: UsageDatabase
    let extensionManager: SystemExtensionManager
    let launchAtLogin: LaunchAtLoginManager
    private let resolver: ProcessAppResolver
    private let monitorService: NetworkMonitorService
    private let ipcClient: FirewallIPCClient
    private let ruleEngine = FirewallRuleEngine()
    private var cancellables = Set<AnyCancellable>()

    // MARK: - Navigation & Live Telemetry
    @Published var selectedSection: SidebarSection = .overview
    @Published private(set) var apps: [AppTrafficSnapshot] = []
    @Published private(set) var liveThroughputHistory: [ThroughputPoint] = []
    @Published private(set) var currentDownloadSpeed: Double = 0
    @Published private(set) var currentUploadSpeed: Double = 0
    @Published private(set) var todayTotalIn: UInt64 = 0
    @Published private(set) var todayTotalOut: UInt64 = 0
    @Published private(set) var isExtensionConnected: Bool = false

    // MARK: - Firewall State
    @Published var isFirewallEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isFirewallEnabled, forKey: Keys.firewallEnabled)
            syncFirewallConfiguration()
        }
    }
    @Published var defaultPolicy: DefaultFirewallPolicy {
        didSet {
            UserDefaults.standard.set(defaultPolicy.rawValue, forKey: Keys.defaultPolicy)
            syncFirewallConfiguration()
        }
    }
    @Published var protectEssentialSystemProcesses: Bool {
        didSet {
            UserDefaults.standard.set(protectEssentialSystemProcesses, forKey: Keys.protectEssential)
            syncFirewallConfiguration()
        }
    }
    @Published private(set) var rules: [FirewallRule] = []
    @Published private(set) var firewallEvents: [FirewallEvent] = []

    // MARK: - User Preferences
    @Published var samplingIntervalSeconds: Int {
        didSet {
            UserDefaults.standard.set(samplingIntervalSeconds, forKey: Keys.samplingInterval)
            monitorService.updateSamplingInterval(samplingIntervalSeconds)
        }
    }
    @Published var groupHelperProcesses: Bool {
        didSet {
            UserDefaults.standard.set(groupHelperProcesses, forKey: Keys.groupHelpers)
            monitorService.setGroupHelperProcesses(groupHelperProcesses)
        }
    }
    @Published var menuBarDisplayMode: MenuBarDisplayMode {
        didSet {
            UserDefaults.standard.set(menuBarDisplayMode.rawValue, forKey: Keys.menuBarMode)
        }
    }
    @Published var startMinimizedToMenuBar: Bool {
        didSet {
            UserDefaults.standard.set(startMinimizedToMenuBar, forKey: Keys.startMinimized)
        }
    }
    @Published var retentionDays: Int {
        didSet {
            UserDefaults.standard.set(retentionDays, forKey: Keys.retentionDays)
            database.pruneHistory(olderThanDays: retentionDays)
        }
    }

    // MARK: - History View Cache
    @Published var selectedHistoryRange: HistoryTimeRange = .last24Hours
    @Published var selectedHistoryAppID: String? = nil
    @Published private(set) var historyBuckets: [UsageHistoryBucket] = []
    @Published private(set) var historyAppSummaries: [AppUsageSummary] = []

    private var allTimeTotalsByApp: [String: (bytesIn: UInt64, bytesOut: UInt64)] = [:]
    private var rulesByIdentifier: [String: FirewallRule] = [:]
    private let maxLivePoints = 60
    private let maxInMemoryEvents = 400

    private enum Keys {
        static let firewallEnabled = "settings.firewallEnabled"
        static let defaultPolicy = "settings.defaultPolicy"
        static let protectEssential = "settings.protectEssentialSystemProcesses"
        static let samplingInterval = "settings.samplingIntervalSeconds"
        static let groupHelpers = "settings.groupHelperProcesses"
        static let menuBarMode = "settings.menuBarDisplayMode"
        static let startMinimized = "settings.startMinimizedToMenuBar"
        static let retentionDays = "settings.retentionDays"
    }

    init() {
        let db: UsageDatabase
        do {
            db = try UsageDatabase()
        } catch {
            // Fall back to in-memory database if disk path is inaccessible so the UI still launches.
            db = try! UsageDatabase(path: ":memory:")
        }
        self.database = db
        self.extensionManager = SystemExtensionManager()
        self.launchAtLogin = LaunchAtLoginManager()
        self.resolver = ProcessAppResolver()
        self.monitorService = NetworkMonitorService(resolver: resolver)
        self.ipcClient = FirewallIPCClient()

        let defaults = UserDefaults.standard
        self.isFirewallEnabled = defaults.object(forKey: Keys.firewallEnabled) as? Bool ?? true
        self.defaultPolicy = (defaults.string(forKey: Keys.defaultPolicy).flatMap(DefaultFirewallPolicy.init)) ?? .allowByDefault
        self.protectEssentialSystemProcesses = defaults.object(forKey: Keys.protectEssential) as? Bool ?? true
        self.samplingIntervalSeconds = defaults.object(forKey: Keys.samplingInterval) as? Int ?? 2
        self.groupHelperProcesses = defaults.object(forKey: Keys.groupHelpers) as? Bool ?? true
        self.menuBarDisplayMode = (defaults.string(forKey: Keys.menuBarMode).flatMap(MenuBarDisplayMode.init)) ?? .iconAndSpeed
        self.startMinimizedToMenuBar = defaults.object(forKey: Keys.startMinimized) as? Bool ?? false
        self.retentionDays = defaults.object(forKey: Keys.retentionDays) as? Int ?? 90

        resolver.groupHelperProcessesUnderParentApp = groupHelperProcesses

        bindServices()
        loadInitialData()
        startMonitoring()
    }

    // MARK: - Computed Summaries

    var blockedAppsCount: Int {
        rules.filter { $0.isEnabled && $0.action == .block }.count
    }

    var activeAppsCount: Int {
        apps.filter { $0.totalSpeed > 0.5 }.count
    }

    var todayTotalBytes: UInt64 {
        todayTotalIn &+ todayTotalOut
    }

    var menuBarTitleText: String {
        switch menuBarDisplayMode {
        case .iconOnly:
            return ""
        case .iconAndSpeed, .compactSpeedOnly:
            let down = ByteFormatter.compactSpeedString(fromBytesPerSecond: currentDownloadSpeed)
            let up = ByteFormatter.compactSpeedString(fromBytesPerSecond: currentUploadSpeed)
            return "↓\(down) ↑\(up)"
        }
    }

    var showMenuBarIcon: Bool {
        menuBarDisplayMode != .compactSpeedOnly
    }

    // MARK: - Lifecycle

    func startMonitoring() {
        monitorService.start(intervalSeconds: samplingIntervalSeconds)
        extensionManager.refreshStatus()
        ipcClient.connect()
    }

    func shutdown() {
        monitorService.stop()
        ipcClient.disconnect()
    }

    // MARK: - Firewall Rule Actions

    func rule(for appIdentifier: String) -> FirewallRule? {
        rulesByIdentifier[appIdentifier.lowercased()]
    }

    func effectiveAction(for app: AppIdentity) -> RuleAction {
        ruleEngine.evaluate(
            appIdentifier: app.identifier,
            executablePath: app.executablePath,
            direction: .outbound
        ).action
    }

    func isAppBlocked(_ app: AppIdentity) -> Bool {
        effectiveAction(for: app) == .block
    }

    func toggleBlock(for app: AppIdentity) {
        let currentlyBlocked = isAppBlocked(app)
        let targetAction: RuleAction = currentlyBlocked ? .allow : .block

        // In allow-by-default mode, unblocking an explicitly blocked app removes the block rule cleanly
        // unless the user wants an explicit allow rule.
        if !currentlyBlocked {
            setRule(for: app, action: .block, direction: .both)
        } else if defaultPolicy == .allowByDefault {
            removeRule(forAppIdentifier: app.identifier)
        } else {
            setRule(for: app, action: targetAction, direction: .both)
        }
    }

    func setRule(
        for app: AppIdentity,
        action: RuleAction,
        direction: RuleDirection = .both,
        isEnabled: Bool = true,
        notes: String = ""
    ) {
        let existing = rule(for: app.identifier)
        let rule = FirewallRule(
            id: existing?.id ?? UUID(),
            appIdentifier: app.identifier,
            appName: app.name,
            executablePath: app.executablePath ?? existing?.executablePath,
            action: action,
            direction: direction,
            isEnabled: isEnabled,
            createdAt: existing?.createdAt ?? Date(),
            updatedAt: Date(),
            notes: notes.isEmpty ? (existing?.notes ?? "") : notes
        )
        database.upsertRule(rule)
        reloadRulesAndSync()
    }

    func updateRule(_ updated: FirewallRule) {
        var mutable = updated
        mutable.updatedAt = Date()
        database.upsertRule(mutable)
        reloadRulesAndSync()
    }

    func removeRule(forAppIdentifier appIdentifier: String) {
        database.deleteRule(appIdentifier: appIdentifier)
        reloadRulesAndSync()
    }

    func presentAddApplicationRulePanel() {
        let panel = NSOpenPanel()
        panel.title = "Choose Application to Configure Firewall Rule"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle, .unixExecutable]

        if panel.runModal() == .OK, let url = panel.url {
            let identity = ProcessAppResolver.resolve(appURL: url)
            let defaultAction: RuleAction = (defaultPolicy == .allowByDefault) ? .block : .allow
            setRule(for: identity, action: defaultAction, direction: .both)
        }
    }

    // MARK: - History & Export

    func refreshHistory() {
        let range = selectedHistoryRange
        let appID = selectedHistoryAppID
        historyBuckets = database.fetchTimeSeries(range: range, appIdentifier: appID)
        historyAppSummaries = database.fetchAppSummaries(range: range)
    }

    func fetchAppHistory(appIdentifier: String, range: HistoryTimeRange) -> [UsageHistoryBucket] {
        database.fetchTimeSeries(range: range, appIdentifier: appIdentifier)
    }

    func fetchEvents(forAppIdentifier appIdentifier: String) -> [FirewallEvent] {
        database.fetchFirewallEvents(limit: 100, appIdentifier: appIdentifier)
    }

    func clearActivityLog() {
        database.clearFirewallEvents()
        firewallEvents.removeAll()
    }

    func clearUsageHistory() {
        database.clearAllUsageHistory()
        allTimeTotalsByApp.removeAll()
        todayTotalIn = 0
        todayTotalOut = 0
        monitorService.resetSessionCounters()
        refreshHistory()
    }

    func exportHistoryCSV(range: HistoryTimeRange) {
        let csv = database.exportUsageCSV(range: range)
        let panel = NSSavePanel()
        panel.title = "Export Network Usage History"
        panel.nameFieldStringValue = "macfirewall-usage-\(range.shortTitle.lowercased()).csv"
        panel.allowedContentTypes = [.commaSeparatedText]

        if panel.runModal() == .OK, let url = panel.url {
            try? csv.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    func revealInFinder(path: String?) {
        guard let path, FileManager.default.fileExists(atPath: path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    // MARK: - Private Wiring

    private func bindServices() {
        extensionManager.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        launchAtLogin.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        extensionManager.onFilterBecameActive = { [weak self] in
            self?.ipcClient.connect()
            self?.syncFirewallConfiguration()
        }

        ipcClient.onConnectionStateChanged = { [weak self] connected in
            Task { @MainActor [weak self] in
                self?.isExtensionConnected = connected
                if connected {
                    self?.syncFirewallConfiguration()
                }
            }
        }

        ipcClient.onFirewallEvent = { [weak self] event in
            guard let self else { return }
            self.database.recordFirewallEvent(event)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.firewallEvents.insert(event, at: 0)
                if self.firewallEvents.count > self.maxInMemoryEvents {
                    self.firewallEvents.removeLast(self.firewallEvents.count - self.maxInMemoryEvents)
                }
            }
        }

        monitorService.onUpdate = { [weak self] update in
            guard let self else { return }
            self.database.recordTrafficBatch(update.deltaRecords, at: update.timestamp)

            Task { @MainActor [weak self] in
                self?.applyMonitorUpdate(update)
            }
        }
    }

    private func loadInitialData() {
        database.pruneHistory(olderThanDays: retentionDays)
        allTimeTotalsByApp = database.fetchAllTimeTotalsByApp()

        let startOfDay = Calendar.current.startOfDay(for: Date())
        let today = database.fetchTotalUsage(since: startOfDay)
        todayTotalIn = today.bytesIn
        todayTotalOut = today.bytesOut

        // Pre-populate known apps from history so the user immediately sees historical apps.
        let historicalApps = database.fetchAllKnownApps()
        self.apps = historicalApps.map { identity in
            let totals = allTimeTotalsByApp[identity.identifier] ?? (0, 0)
            return AppTrafficSnapshot(
                app: identity,
                totalHistoricalBytesIn: totals.bytesIn,
                totalHistoricalBytesOut: totals.bytesOut
            )
        }

        self.firewallEvents = database.fetchFirewallEvents(limit: 200)
        reloadRulesAndSync()
        refreshHistory()
    }

    private func applyMonitorUpdate(_ update: NetworkMonitorUpdate) {
        currentDownloadSpeed = update.totalBytesInPerSecond
        currentUploadSpeed = update.totalBytesOutPerSecond

        for record in update.deltaRecords {
            var current = allTimeTotalsByApp[record.app.identifier] ?? (0, 0)
            current.bytesIn &+= record.bytesIn
            current.bytesOut &+= record.bytesOut
            allTimeTotalsByApp[record.app.identifier] = current

            todayTotalIn &+= record.bytesIn
            todayTotalOut &+= record.bytesOut
        }

        // Merge live snapshots with previously known historical apps so offline apps stay visible.
        var mergedByID: [String: AppTrafficSnapshot] = [:]
        for existing in apps {
            var copy = existing
            copy.bytesInPerSecond = 0
            copy.bytesOutPerSecond = 0
            copy.activePids = []
            copy.activeConnections = 0
            mergedByID[existing.id] = copy
        }

        for snapshot in update.snapshots {
            let totals = allTimeTotalsByApp[snapshot.id] ?? (snapshot.sessionBytesIn, snapshot.sessionBytesOut)
            var enriched = snapshot
            enriched.totalHistoricalBytesIn = totals.bytesIn
            enriched.totalHistoricalBytesOut = totals.bytesOut
            mergedByID[snapshot.id] = enriched
        }

        apps = Array(mergedByID.values)

        liveThroughputHistory.append(
            ThroughputPoint(
                timestamp: update.timestamp,
                bytesInPerSecond: update.totalBytesInPerSecond,
                bytesOutPerSecond: update.totalBytesOutPerSecond
            )
        )
        if liveThroughputHistory.count > maxLivePoints {
            liveThroughputHistory.removeFirst(liveThroughputHistory.count - maxLivePoints)
        }
    }

    private func reloadRulesAndSync() {
        let loaded = database.fetchRules()
        rules = loaded
        rulesByIdentifier = Dictionary(
            loaded.map { ($0.appIdentifier.lowercased(), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        syncFirewallConfiguration()
    }

    private func syncFirewallConfiguration() {
        let payload = FirewallConfigurationPayload(
            isFirewallEnabled: isFirewallEnabled,
            defaultPolicy: defaultPolicy,
            protectEssentialSystemProcesses: protectEssentialSystemProcesses,
            rules: rules,
            updatedAt: Date()
        )
        ruleEngine.update(configuration: payload)
        ipcClient.syncConfiguration(payload)
    }
}
