import Foundation

public struct AntigravityProvider: AgentProvider {
    private static let ioQueue = DispatchQueue(
        label: "dev.agentbaro.provider.antigravity",
        qos: .utility,
        attributes: .concurrent
    )

    public let kind: AgentKind = .antigravity
    private let runner: CommandRunner

    public init(runner: CommandRunner = .shared) {
        self.runner = runner
    }

    public func fetchUsage() async -> AgentUsageSnapshot {
        await withCheckedContinuation { continuation in
            Self.ioQueue.async {
                continuation.resume(returning: self.collectSync())
            }
        }
    }

    private func collectSync() -> AgentUsageSnapshot {
        guard let binaryPath = runner.findBinary(named: kind.cliBinaryName) else {
            return AgentUsageSnapshot(
                agent: .antigravity,
                state: .notInstalled
            )
        }

        // Fast, zero-token non-interactive subcommand: `agy usage --json`
        let result = runner.run(
            executablePath: binaryPath,
            arguments: ["usage", "--json"],
            timeoutSeconds: 12
        )

        // Parse structured JSON from stdout FIRST before loose logged-out checks on stderr.
        if let parsed = AntigravityParser.parseUsageJSON(result.stdout) {
            return AgentUsageSnapshot(
                agent: .antigravity,
                state: .ready,
                planName: parsed.planName,
                windows: parsed.windows,
                credit: parsed.credit,
                sourceDescription: "agy usage --json",
                updatedAt: Date()
            )
        }

        let combined = result.combinedOutput
        if let parsed = AntigravityParser.parseUsageOutput(combined) {
            return AgentUsageSnapshot(
                agent: .antigravity,
                state: .ready,
                planName: parsed.planName,
                windows: parsed.windows,
                credit: parsed.credit,
                sourceDescription: "agy usage",
                updatedAt: Date()
            )
        }

        if AntigravityParser.looksLoggedOut(combined) {
            return AgentUsageSnapshot(
                agent: .antigravity,
                state: .notLoggedIn
            )
        }

        return AgentUsageSnapshot(
            agent: .antigravity,
            state: .error,
            diagnostic: result.timedOut ? .timeout : .parseFailed
        )
    }
}
