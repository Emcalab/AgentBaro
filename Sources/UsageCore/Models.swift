import Foundation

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
        case .claude: return "claude login"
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
    case ready
    case notInstalled
    case notLoggedIn
    case error
}

public struct UsageWindow: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let label: String
    public let usedPercent: Double
    public let resetsAt: Date?
    public let resetDescription: String?

    public init(
        id: String,
        label: String,
        usedPercent: Double,
        resetsAt: Date? = nil,
        resetDescription: String? = nil
    ) {
        self.id = id
        self.label = label
        self.usedPercent = min(max(usedPercent, 0), 100)
        self.resetsAt = resetsAt
        self.resetDescription = resetDescription
    }

    public var remainingPercent: Double {
        max(0, 100 - usedPercent)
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
        self.detailMessage = detailMessage
        self.sourceDescription = sourceDescription
        self.updatedAt = updatedAt
        self.isStale = isStale
    }

    public var primaryUsedPercent: Double? {
        windows.first?.usedPercent
    }

    public var maxUsedPercent: Double? {
        windows.map(\.usedPercent).max()
    }
}

public struct UsageStoreSnapshot: Codable, Sendable, Equatable {
    public let snapshots: [AgentUsageSnapshot]
    public let lastUpdatedAt: Date

    public init(snapshots: [AgentUsageSnapshot], lastUpdatedAt: Date = Date()) {
        self.snapshots = snapshots
        self.lastUpdatedAt = lastUpdatedAt
    }

    public var highestUsedPercent: Double? {
        snapshots
            .filter { $0.state == .ready }
            .compactMap(\.maxUsedPercent)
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
        switch self {
        case .tenMinutes: return "10분마다"
        case .thirtyMinutes: return "30분마다 (기본)"
        case .sixtyMinutes: return "1시간마다"
        case .manualOnly: return "수동 업데이트만"
        }
    }

    public var timeInterval: TimeInterval? {
        rawValue > 0 ? TimeInterval(rawValue) : nil
    }
}
