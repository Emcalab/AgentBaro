import Foundation

public struct AntigravityProvider: AgentProvider {
    public let kind: AgentKind = .antigravity
    private let runner: CommandRunner

    public init(runner: CommandRunner = .shared) {
        self.runner = runner
    }

    public func fetchUsage() async -> AgentUsageSnapshot {
        await Task.detached(priority: .utility) {
            self.collectSync()
        }.value
    }

    private func collectSync() -> AgentUsageSnapshot {
        guard let binaryPath = runner.findBinary(named: kind.cliBinaryName) else {
            return AgentUsageSnapshot(
                agent: .antigravity,
                state: .notInstalled,
                detailMessage: "Antigravity CLI(`agy`)가 설치되어 있지 않습니다. 설치 후 `agy login`으로 로그인해 주세요."
            )
        }

        // Fast, zero-token non-interactive subcommand: `agy usage --json`
        let result = runner.run(
            executablePath: binaryPath,
            arguments: ["usage", "--json"],
            timeoutSeconds: 12
        )

        let combined = result.combinedOutput

        if AntigravityParser.looksLoggedOut(combined) {
            return AgentUsageSnapshot(
                agent: .antigravity,
                state: .notLoggedIn,
                detailMessage: "터미널에서 `agy login`으로 로그인해 주세요."
            )
        }

        if let parsed = AntigravityParser.parseUsageJSON(result.stdout)
            ?? AntigravityParser.parseUsageOutput(combined) {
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

        return AgentUsageSnapshot(
            agent: .antigravity,
            state: .error,
            detailMessage: result.timedOut
                ? "agy usage 응답 시간 초과. 네트워크 연결 후 다시 Update 해주세요."
                : "agy usage 출력을 파싱하지 못했습니다."
        )
    }
}
