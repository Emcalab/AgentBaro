import Foundation

public struct CodexProvider: AgentProvider {
    public let kind: AgentKind = .codex
    private let runner: CommandRunner
    private let codexHomeURL: URL

    public init(
        runner: CommandRunner = .shared,
        codexHomeURL: URL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".codex")
    ) {
        self.runner = runner
        self.codexHomeURL = codexHomeURL
    }

    public func fetchUsage() async -> AgentUsageSnapshot {
        await Task.detached(priority: .utility) {
            self.collectSync()
        }.value
    }

    private func collectSync() -> AgentUsageSnapshot {
        let fm = FileManager.default
        let binaryPath = runner.findBinary(named: kind.cliBinaryName)
        let authFile = codexHomeURL.appendingPathComponent("auth.json")
        let hasLocalAuth = fm.fileExists(atPath: authFile.path)

        // 1. Check local ~/.codex/sessions JSONL rate_limits first (fast & zero-token)
        let sessionResult = readLatestSessionUsage()

        if let binaryPath {
            if !hasLocalAuth && sessionResult == nil {
                return AgentUsageSnapshot(
                    agent: .codex,
                    state: .notLoggedIn,
                    detailMessage: "터미널에서 `codex login`으로 로그인해 주세요."
                )
            }

            // If local session is fresh (< 15 min) use it immediately; otherwise try CLI `/status` and fall back to local session
            if let session = sessionResult,
               Date().timeIntervalSince(session.fileDate) < 900 {
                return makeSnapshot(from: session.parsed, source: "로컬 세션 로그", updatedAt: session.fileDate)
            }

            let ptyResult = runner.runInteractivePTY(
                executablePath: binaryPath,
                arguments: [],
                initialDelaySeconds: 1.5,
                sendInput: "/status\r",
                timeoutSeconds: 9
            ) { output in
                CodexParser.looksLoggedOut(output) || CodexParser.parseCLIStatusOutput(output) != nil
            }

            if CodexParser.looksLoggedOut(ptyResult.stdout) {
                return AgentUsageSnapshot(
                    agent: .codex,
                    state: .notLoggedIn,
                    detailMessage: "터미널에서 `codex login`으로 로그인해 주세요."
                )
            }

            if let parsed = CodexParser.parseCLIStatusOutput(ptyResult.stdout) {
                return makeSnapshot(from: parsed, source: "codex CLI", updatedAt: Date())
            }

            if let session = sessionResult {
                return makeSnapshot(from: session.parsed, source: "로컬 세션 로그", updatedAt: session.fileDate)
            }

            return AgentUsageSnapshot(
                agent: .codex,
                state: .error,
                detailMessage: ptyResult.timedOut
                    ? "codex CLI 응답 시간 초과. 잠시 후 다시 Update 해주세요."
                    : "codex CLI에서 사용량 정보를 찾지 못했습니다."
            )
        }

        // 2. Even if `codex` CLI is not in PATH, support reading existing ~/.codex local session data
        if let session = sessionResult {
            return makeSnapshot(from: session.parsed, source: "로컬 세션 (~/.codex)", updatedAt: session.fileDate)
        }

        if hasLocalAuth {
            return AgentUsageSnapshot(
                agent: .codex,
                state: .error,
                detailMessage: "Codex 로그인 정보는 있으나 아직 사용량 세션 기록이 없습니다. Codex를 한 번 실행하거나 CLI를 설치해 주세요."
            )
        }

        return AgentUsageSnapshot(
            agent: .codex,
            state: .notInstalled,
            detailMessage: "Codex CLI가 설치되어 있지 않습니다. 설치 후 `codex login`으로 로그인해 주세요."
        )
    }

    private func makeSnapshot(
        from parsed: CodexParser.ParsedCodexUsage,
        source: String,
        updatedAt: Date
    ) -> AgentUsageSnapshot {
        AgentUsageSnapshot(
            agent: .codex,
            state: .ready,
            planName: parsed.planName,
            windows: parsed.windows,
            credit: parsed.credit,
            sourceDescription: source,
            updatedAt: updatedAt
        )
    }

    private func readLatestSessionUsage() -> (parsed: CodexParser.ParsedCodexUsage, fileDate: Date)? {
        let sessionsDir = codexHomeURL.appendingPathComponent("sessions")
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: sessionsDir,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        var files: [(url: URL, modDate: Date)] = []
        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension == "jsonl" else { continue }
            let values = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey])
            let modDate = values?.contentModificationDate ?? .distantPast
            files.append((fileURL, modDate))
        }

        files.sort { $0.modDate > $1.modDate }

        for item in files.prefix(8) {
            if let content = try? String(contentsOf: item.url, encoding: .utf8),
               let parsed = CodexParser.parseSessionJSONL(content) {
                return (parsed, item.modDate)
            }
        }
        return nil
    }
}
