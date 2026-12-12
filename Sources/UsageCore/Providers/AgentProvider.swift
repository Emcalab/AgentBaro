import Foundation

public protocol AgentProvider: Sendable {
    var kind: AgentKind { get }
    func fetchUsage() async -> AgentUsageSnapshot
}
