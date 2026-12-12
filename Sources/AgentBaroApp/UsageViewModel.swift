import AppKit
import Foundation
import UsageCore

@MainActor
final class UsageViewModel: ObservableObject {
    private static let intervalDefaultsKey = "AgentBaro.refreshIntervalSeconds"
    private static let languageDefaultsKey = "AgentBaro.language"

    @Published var snapshots: [AgentUsageSnapshot] = []
    @Published var lastUpdatedAt: Date?
    @Published var isRefreshing: Bool = false
    @Published var copiedCommandAgent: AgentKind?
    @Published var refreshInterval: RefreshInterval {
        didSet {
            UserDefaults.standard.set(refreshInterval.rawValue, forKey: Self.intervalDefaultsKey)
            rescheduleTimer()
            onStatusChanged?()
        }
    }
    @Published var language: AppLanguage {
        didSet {
            UserDefaults.standard.set(language.rawValue, forKey: Self.languageDefaultsKey)
            onStatusChanged?()
        }
    }

    var onStatusChanged: (() -> Void)?

    private let collector: UsageCollector
    private var timer: Timer?

    init(collector: UsageCollector = UsageCollector()) {
        self.collector = collector

        let savedRaw = UserDefaults.standard.object(forKey: Self.intervalDefaultsKey) as? Int
        self.refreshInterval = savedRaw.flatMap(RefreshInterval.init(rawValue:)) ?? .thirtyMinutes

        let savedLangRaw = UserDefaults.standard.string(forKey: Self.languageDefaultsKey)
        let resolvedLang = savedLangRaw.flatMap(AppLanguage.init(rawValue:)) ?? .en
        self.language = resolvedLang

        if let cached = collector.loadCached() {
            self.snapshots = cached.snapshots
            self.lastUpdatedAt = cached.lastUpdatedAt
        } else {
            self.snapshots = AgentKind.allCases.map {
                AgentUsageSnapshot(agent: $0, state: .error, detailMessage: L10n.waitingFirstFetch(resolvedLang))
            }
        }
    }

    func start() {
        rescheduleTimer()
        refreshNow()
    }

    func refreshNow() {
        guard !isRefreshing else { return }
        isRefreshing = true
        onStatusChanged?()

        Task { [weak self] in
            guard let self else { return }
            let result = await collector.refreshAll()
            self.snapshots = result.snapshots
            self.lastUpdatedAt = result.lastUpdatedAt
            self.isRefreshing = false
            self.onStatusChanged?()
        }
    }

    var highestUsedPercent: Double? {
        snapshots
            .filter { $0.state == .ready }
            .compactMap(\.maxUsedPercent)
            .max()
    }

    var menuBarBadgeText: String {
        if isRefreshing {
            return " ..."
        }
        if let maxPct = highestUsedPercent {
            return " \(Int(round(maxPct)))%"
        }
        return ""
    }

    var lastUpdatedDisplayText: String {
        guard let lastUpdatedAt else {
            return isRefreshing ? L10n.collecting(language) : L10n.notUpdatedYet(language)
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = language.locale
        formatter.unitsStyle = .short
        let relative = formatter.localizedString(for: lastUpdatedAt, relativeTo: Date())
        return isRefreshing ? L10n.updatingWithPrevious(relative, language) : relative
    }

    func copyCommand(_ command: String, for agent: AgentKind) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(command, forType: .string)

        copiedCommandAgent = agent
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            if self?.copiedCommandAgent == agent {
                self?.copiedCommandAgent = nil
            }
        }
    }

    func openTerminalWithCopiedCommand(_ command: String, for agent: AgentKind) {
        copyCommand(command, for: agent)
        let terminalURL = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: terminalURL, configuration: config)
    }

    private func rescheduleTimer() {
        timer?.invalidate()
        timer = nil

        guard let seconds = refreshInterval.timeInterval else { return }
        let newTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshNow()
            }
        }
        newTimer.tolerance = min(60, seconds * 0.1)
        timer = newTimer
    }
}
