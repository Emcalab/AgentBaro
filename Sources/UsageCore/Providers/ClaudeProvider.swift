import Foundation

public struct ClaudeProvider: AgentProvider {
    public let kind: AgentKind = .claude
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
                agent: .claude,
                state: .notInstalled,
                detailMessage: "Claude Code CLI가 설치되어 있지 않습니다. 설치 후 `claude login`으로 로그인해 주세요."
            )
        }

        // Fast non-interactive check if `claude auth status` is supported
        let authCheck = runner.run(
            executablePath: binaryPath,
            arguments: ["auth", "status"],
            timeoutSeconds: 5
        )
        let authText = authCheck.combinedOutput.lowercased()
        if authText.contains("\"loggedin\": false")
            || authText.contains("\"loggedin\":false")
            || authText.contains("not logged in") {
            return AgentUsageSnapshot(
                agent: .claude,
                state: .notLoggedIn,
                detailMessage: "터미널에서 `claude login`으로 로그인해 주세요."
            )
        }

        // Run interactive `/usage` via PTY without sending any LLM prompt
        let ptyResult = runner.runInteractivePTY(
            executablePath: binaryPath,
            arguments: [],
            initialDelaySeconds: 1.8,
            sendInput: "/usage\r",
            timeoutSeconds: 11
        ) { output in
            ClaudeParser.looksLoggedOut(output) || ClaudeParser.parseUsageOutput(output) != nil
        }

        if ClaudeParser.looksLoggedOut(ptyResult.stdout) {
            return AgentUsageSnapshot(
                agent: .claude,
                state: .notLoggedIn,
                detailMessage: "터미널에서 `claude login`으로 로그인해 주세요."
            )
        }

        if let parsed = ClaudeParser.parseUsageOutput(ptyResult.stdout) {
            return AgentUsageSnapshot(
                agent: .claude,
                state: .ready,
                planName: parsed.planName,
                windows: parsed.windows,
                credit: parsed.credit,
                sourceDescription: "claude CLI (/usage)",
                updatedAt: Date()
            )
        }

        return AgentUsageSnapshot(
            agent: .claude,
            state: .error,
            detailMessage: ptyResult.timedOut
                ? "claude CLI 응답 시간 초과. 터미널에서 `claude` 실행 후 신뢰/로그인 프롬프트가 있는지 확인해 주세요."
                : "claude `/usage` 출력을 파싱하지 못했습니다."
        )
    }
}
