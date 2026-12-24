import AppKit
import Foundation
import UsageCore

@MainActor
final class UsageViewModel: ObservableObject {
    private static let intervalDefaultsKey = "AgentBaro.refreshIntervalSeconds"
    private static let languageDefaultsKey = "AgentBaro.language"
    /// Exceeds ClaudeProvider's worst-case sequential budget (~48s) so valid slow refreshes are never discarded.
    private static let hardRefreshTimeoutSeconds: TimeInterval = 65

    @Published var snapshots: [AgentUsageSnapshot] = []
    @Published var lastUpdatedAt: Date?
    @Published var isRefreshing: Bool = false
    @Published var copiedCommandAgent: AgentKind?
    @Published var refreshInterval: RefreshInterval {
        didSet {
            if persistPreferences {
                UserDefaults.standard.set(refreshInterval.rawValue, forKey: Self.intervalDefaultsKey)
                rescheduleTimer()
            }
            onStatusChanged?()
        }
    }
    @Published var language: AppLanguage {
        didSet {
            if persistPreferences {
                UserDefaults.standard.set(language.rawValue, forKey: Self.languageDefaultsKey)
            }
            onStatusChanged?()
        }
    }

    var onStatusChanged: (() -> Void)?

    private let collector: UsageCollector
    private let persistPreferences: Bool
    private var timer: Timer?
    private var refreshTask: Task<Void, Never>?
    private var watchdogTask: Task<Void, Never>?
    private var refreshGeneration: UInt64 = 0
    private var copyResetTask: Task<Void, Never>?
    private var wakeDebounceTask: Task<Void, Never>?
    private var workspaceObservers: [NSObjectProtocol] = []
    private let relativeFormatter: RelativeDateTimeFormatter = {
        let fmt = RelativeDateTimeFormatter()
        fmt.unitsStyle = .short
        return fmt
    }()

    init(
        collector: UsageCollector = UsageCollector(),
        loadCache: Bool = true,
        persistPreferences: Bool = true
    ) {
        self.collector = collector
        self.persistPreferences = persistPreferences

        if persistPreferences {
            let savedRaw = UserDefaults.standard.object(forKey: Self.intervalDefaultsKey) as? Int
            self.refreshInterval = savedRaw.flatMap(RefreshInterval.init(rawValue:)) ?? .thirtyMinutes

            let savedLangRaw = UserDefaults.standard.string(forKey: Self.languageDefaultsKey)
            self.language = savedLangRaw.flatMap(AppLanguage.init(rawValue:)) ?? .en
        } else {
            self.refreshInterval = .thirtyMinutes
            self.language = .en
        }

        if loadCache, let cached = collector.loadCached() {
            self.snapshots = cached.snapshots
            self.lastUpdatedAt = cached.lastUpdatedAt
        } else {
            self.snapshots = AgentKind.allCases.map {
                AgentUsageSnapshot(agent: $0, state: .loading, diagnostic: .waitingFirstFetch)
            }
        }
    }

    deinit {
        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
    }

    func start() {
        setupSleepWakeObservers()
        rescheduleTimer()
        refreshNow(manual: false)
    }

    func shutdown() {
        timer?.invalidate()
        timer = nil
        wakeDebounceTask?.cancel()
        wakeDebounceTask = nil
        copyResetTask?.cancel()
        copyResetTask = nil
        refreshTask?.cancel()
        refreshTask = nil
        watchdogTask?.cancel()
        watchdogTask = nil
        refreshGeneration &+= 1
        isRefreshing = false
        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        workspaceObservers.removeAll()
    }

    func refreshNow(manual: Bool = true) {
        guard !isRefreshing else { return }
        refreshGeneration &+= 1
        let gen = refreshGeneration
        isRefreshing = true
        onStatusChanged?()

        let collector = self.collector

        // Unstructured watchdog guarantees `isRefreshing` can never remain stuck even if an OS call stalls.
        watchdogTask?.cancel()
        watchdogTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.hardRefreshTimeoutSeconds))
            guard let self, !Task.isCancelled, self.refreshGeneration == gen, self.isRefreshing else { return }
            self.isRefreshing = false
            self.refreshTask = nil
            // Transition any still-loading placeholders to a clear timeout diagnostic.
            if self.snapshots.contains(where: { $0.state == .loading }) {
                self.snapshots = self.snapshots.map { snap in
                    guard snap.state == .loading else { return snap }
                    return AgentUsageSnapshot(agent: snap.agent, state: .error, diagnostic: .timeout)
                }
            }
            self.onStatusChanged?()
        }

        refreshTask = Task { [weak self] in
            let result = await collector.refreshAll(clearBinaryCache: manual)
            guard let self, !Task.isCancelled else { return }
            // Apply valid results even if the watchdog already cleared the spinner, so data is never lost.
            self.snapshots = result.snapshots
            self.lastUpdatedAt = result.lastUpdatedAt
            if self.refreshGeneration == gen {
                self.watchdogTask?.cancel()
                self.watchdogTask = nil
                self.refreshTask = nil
                self.isRefreshing = false
            }
            self.onStatusChanged?()
        }
    }

    /// Highest active used percentage among non-stale ready snapshots whose windows haven't expired.
    var highestUsedPercent: Double? {
        highestUsedPercent(relativeTo: Date())
    }

    func highestUsedPercent(relativeTo now: Date) -> Double? {
        snapshots
            .filter { $0.state == .ready && !$0.isStale }
            .compactMap { $0.activeMaxUsedPercent(relativeTo: now) }
            .filter(\.isFinite)
            .max()
    }

    var menuBarBadgeText: String {
        if isRefreshing {
            return " ..."
        }
        if let maxPct = highestUsedPercent {
            return " \(Int(round(maxPct.safePercent)))%"
        }
        if snapshots.contains(where: { $0.state == .ready && $0.isStale }) {
            return " ~"
        }
        return ""
    }

    var lastUpdatedDisplayText: String {
        lastUpdatedDisplayText(relativeTo: Date())
    }

    func lastUpdatedDisplayText(relativeTo now: Date) -> String {
        guard let lastUpdatedAt else {
            return isRefreshing ? L10n.collecting(language) : L10n.notUpdatedYet(language)
        }
        relativeFormatter.locale = language.locale
        let relative = relativeFormatter.localizedString(for: lastUpdatedAt, relativeTo: now)
        return isRefreshing ? L10n.updatingWithPrevious(relative, language) : relative
    }

    func copyCommand(_ command: String, for agent: AgentKind) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(command, forType: .string)

        copiedCommandAgent = agent
        copyResetTask?.cancel()
        copyResetTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            if self?.copiedCommandAgent == agent {
                self?.copiedCommandAgent = nil
            }
        }
    }

    func openTerminalWithCopiedCommand(_ command: String, for agent: AgentKind) {
        copyCommand(command, for: agent)
        let terminalURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
            ?? URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: terminalURL, configuration: config)
    }

    private func setupSleepWakeObservers() {
        guard workspaceObservers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter

        let sleepObs = center.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.timer?.invalidate()
                self?.timer = nil
                self?.wakeDebounceTask?.cancel()
                self?.wakeDebounceTask = nil
            }
        }

        let wakeObs = center.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.rescheduleTimer()
                self.wakeDebounceTask?.cancel()
                // Wait ~4 seconds after wake so Wi-Fi/DNS finishes reassociating before probing CLIs.
                self.wakeDebounceTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(4))
                    guard let self, !Task.isCancelled else { return }
                    guard let interval = self.refreshInterval.timeInterval else { return }
                    let needsRefresh: Bool
                    if let last = self.lastUpdatedAt {
                        needsRefresh = Date().timeIntervalSince(last) >= interval
                            || self.snapshots.contains(where: { $0.isStale || $0.state == .error })
                    } else {
                        needsRefresh = true
                    }
                    if needsRefresh {
                        self.refreshNow(manual: false)
                    }
                }
            }
        }

        workspaceObservers = [sleepObs, wakeObs]
    }

    private func rescheduleTimer() {
        timer?.invalidate()
        timer = nil

        guard let seconds = refreshInterval.timeInterval else { return }
        let newTimer = Timer(timeInterval: seconds, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshNow(manual: false)
            }
        }
        newTimer.tolerance = min(60, seconds * 0.1)
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
    }
}
