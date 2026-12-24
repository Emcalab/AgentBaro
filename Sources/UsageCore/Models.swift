import Foundation

public extension Double {
    /// Clamps any floating-point percentage safely into `0...100`, turning `NaN` / `±∞` into `0`.
    var safePercent: Double {
        guard isFinite else { return 0 }
        return min(max(self, 0), 100)
    }
}

public enum AgentKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case claude
    case codex
    case antigravity

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        }
    }

    public var cliBinaryName: String {
        switch self {
        case .claude: return "claude"
        case .codex: return "codex"
        case .antigravity: return "agy"
        }
    }

    public var installCommand: String {
        switch self {
        case .claude: return "curl -fsSL https://claude.ai/install.sh | bash"
        case .codex: return "npm install -g @openai/codex"
        case .antigravity: return "curl -fsSL https://antigravity.google/cli/install.sh | bash"
        }
    }

    public var loginCommand: String {
        switch self {
        case .claude: return "claude auth login"
        case .codex: return "codex login"
        case .antigravity: return "agy login"
        }
    }

    public var symbolName: String {
        switch self {
        case .claude: return "sparkles"
        case .codex: return "terminal"
        case .antigravity: return "diamond"
        }
    }
}

public enum AgentAuthState: String, Codable, Sendable, Equatable {
    case loading
    case ready
    case notInstalled
    case notLoggedIn
    case error
}

/// Structured, localizable diagnostic reason attached to error or stale snapshots.
public enum UsageDiagnostic: Codable, Sendable, Equatable {
    case waitingFirstFetch
    case timeout
    case parseFailed
    case rateLimited
    case loadFailed
    case noUsageLimits
    case trustRequired(workspacePath: String)
    case unsupportedProvider(provider: String)
    case promptNotReady
    case exitedEarly(code: Int32, bySignal: Bool)
    case staleFallback
    case offlineLocalSession
    case codexNoSessions
    case collectionFailed

    /// Whether a transient failure may safely fall back to recent cached data.
    public var isTransient: Bool {
        switch self {
        case .timeout, .parseFailed, .rateLimited, .loadFailed, .staleFallback,
             .offlineLocalSession, .collectionFailed, .promptNotReady, .exitedEarly:
            return true
        case .waitingFirstFetch, .noUsageLimits, .trustRequired, .unsupportedProvider, .codexNoSessions:
            return false
        }
    }
}

public struct UsageWindow: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let label: String
    public let usedPercent: Double
    public let resetsAt: Date?
    public let resetDescription: String?
    public let durationMinutes: Int?
    public let windowGroup: String?
    public let windowType: String?
    public let isUnusedFull: Bool

    public init(
        id: String,
        label: String,
        usedPercent: Double,
        resetsAt: Date? = nil,
        resetDescription: String? = nil,
        durationMinutes: Int? = nil,
        windowGroup: String? = nil,
        windowType: String? = nil,
        isUnusedFull: Bool = false
    ) {
        self.id = id
        self.label = label
        self.usedPercent = usedPercent.safePercent
        self.resetsAt = resetsAt
        self.resetDescription = resetDescription
        self.durationMinutes = durationMinutes
        self.windowGroup = windowGroup
        self.windowType = windowType
        self.isUnusedFull = isUnusedFull
    }

    private enum CodingKeys: String, CodingKey {
        case id, label, usedPercent, resetsAt, resetDescription
        case durationMinutes, windowGroup, windowType, isUnusedFull
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = try container.decode(String.self, forKey: .id)
        let label = try container.decode(String.self, forKey: .label)
        let rawPercent = try container.decode(Double.self, forKey: .usedPercent)
        guard rawPercent.isFinite else {
            throw DecodingError.dataCorruptedError(
                forKey: .usedPercent,
                in: container,
                debugDescription: "Non-finite usage percentage"
            )
        }
        let resetsAt = try container.decodeIfPresent(Date.self, forKey: .resetsAt)
        let resetDescription = try container.decodeIfPresent(String.self, forKey: .resetDescription)
        let durationMinutes = try container.decodeIfPresent(Int.self, forKey: .durationMinutes)
        let windowGroup = try container.decodeIfPresent(String.self, forKey: .windowGroup)
        let windowType = try container.decodeIfPresent(String.self, forKey: .windowType)
        let isUnusedFull = try container.decodeIfPresent(Bool.self, forKey: .isUnusedFull) ?? false

        self.init(
            id: id,
            label: label,
            usedPercent: rawPercent,
            resetsAt: resetsAt,
            resetDescription: resetDescription,
            durationMinutes: durationMinutes,
            windowGroup: windowGroup,
            windowType: windowType,
            isUnusedFull: isUnusedFull
        )
    }

    public var remainingPercent: Double {
        max(0, 100 - usedPercent.safePercent)
    }

    /// True when the window has a known reset timestamp that is already in the past.
    public func isExpired(relativeTo now: Date = Date()) -> Bool {
        guard let resetsAt else { return false }
        return resetsAt <= now
    }
}

public struct CreditInfo: Codable, Sendable, Equatable {
    public let label: String
    public let balanceText: String
    public let isUnlimited: Bool

    public init(label: String, balanceText: String, isUnlimited: Bool = false) {
        self.label = label
        self.balanceText = balanceText
        self.isUnlimited = isUnlimited
    }
}

public struct AgentUsageSnapshot: Codable, Sendable, Equatable, Identifiable {
    public var id: String { agent.rawValue }
    public let agent: AgentKind
    public let state: AgentAuthState
    public let planName: String?
    public let windows: [UsageWindow]
    public let credit: CreditInfo?
    public let diagnostic: UsageDiagnostic?
    public let detailMessage: String?
    public let sourceDescription: String?
    public let updatedAt: Date
    public let isStale: Bool

    public init(
        agent: AgentKind,
        state: AgentAuthState,
        planName: String? = nil,
        windows: [UsageWindow] = [],
        credit: CreditInfo? = nil,
        diagnostic: UsageDiagnostic? = nil,
        detailMessage: String? = nil,
        sourceDescription: String? = nil,
        updatedAt: Date = Date(),
        isStale: Bool = false
    ) {
        self.agent = agent
        self.state = state
        self.planName = planName
        self.windows = windows
        self.credit = credit
        self.diagnostic = diagnostic
        self.detailMessage = detailMessage
        self.sourceDescription = sourceDescription
        self.updatedAt = updatedAt
        self.isStale = isStale
    }

    public var primaryUsedPercent: Double? {
        windows.first?.usedPercent.safePercent
    }

    public var maxUsedPercent: Double? {
        windows.map { $0.usedPercent.safePercent }.max()
    }

    /// Highest used percentage among windows that have not already passed their reset time.
    public func activeMaxUsedPercent(relativeTo now: Date = Date()) -> Double? {
        let active = windows.filter { !$0.isExpired(relativeTo: now) }
        return active.map { $0.usedPercent.safePercent }.max()
    }
}

public struct UsageStoreSnapshot: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 2

    public let schemaVersion: Int
    public let snapshots: [AgentUsageSnapshot]
    public let lastUpdatedAt: Date
    public let lastAttemptAt: Date?

    public init(
        snapshots: [AgentUsageSnapshot],
        lastUpdatedAt: Date = Date(),
        lastAttemptAt: Date? = nil,
        schemaVersion: Int = UsageStoreSnapshot.currentSchemaVersion
    ) {
        self.schemaVersion = schemaVersion
        self.snapshots = snapshots
        self.lastUpdatedAt = lastUpdatedAt
        self.lastAttemptAt = lastAttemptAt
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, snapshots, lastUpdatedAt, lastAttemptAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        self.snapshots = try container.decode([AgentUsageSnapshot].self, forKey: .snapshots)
        self.lastUpdatedAt = try container.decode(Date.self, forKey: .lastUpdatedAt)
        self.lastAttemptAt = try container.decodeIfPresent(Date.self, forKey: .lastAttemptAt)
    }

    /// Highest active used percentage across non-stale ready snapshots.
    public var highestUsedPercent: Double? {
        highestActiveUsedPercent(relativeTo: Date())
    }

    public func highestActiveUsedPercent(relativeTo now: Date) -> Double? {
        snapshots
            .filter { $0.state == .ready && !$0.isStale }
            .compactMap { $0.activeMaxUsedPercent(relativeTo: now) }
            .filter(\.isFinite)
            .max()
    }
}

public enum RefreshInterval: Int, CaseIterable, Identifiable, Codable, Sendable {
    case tenMinutes = 600
    case thirtyMinutes = 1800
    case sixtyMinutes = 3600
    case manualOnly = 0

    public var id: Int { rawValue }

    public var displayName: String {
        L10n.intervalDisplayName(self, .ko)
    }

    public var timeInterval: TimeInterval? {
        rawValue > 0 ? TimeInterval(rawValue) : nil
    }
}
