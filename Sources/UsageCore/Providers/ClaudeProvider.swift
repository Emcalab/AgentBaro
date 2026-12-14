import Foundation

public struct ClaudeProvider: AgentProvider {
    public let kind: AgentKind = .claude
    private let runner: CommandRunner
    private let workingDirectory: URL

    public init(runner: CommandRunner = .shared, workingDirectory: URL? = nil) {
        self.runner = runner
        self.workingDirectory = workingDirectory ?? ClaudeProvider.defaultWorkingDirectory
    }

    /// Dedicated, empty folder the CLI is started in.
    ///
    /// A GUI app's working directory is `/`. Claude Code shows its folder-trust dialog there, and the
    /// dialog's default answer is "No, exit", so the `\r` that submits `/usage` used to quit the CLI.
    public static var defaultWorkingDirectory: URL {
        agentBaroSupportDirectory.appendingPathComponent("ClaudeWorkspace", isDirectory: true)
    }

    /// Last PTY capture (rendered screen + raw bytes), overwritten on every refresh. Useful when parsing fails.
    public static var debugCaptureURL: URL {
        agentBaroSupportDirectory
            .appendingPathComponent("debug", isDirectory: true)
            .appendingPathComponent("claude-last.txt")
    }

    private static var agentBaroSupportDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport.appendingPathComponent("AgentBaro", isDirectory: true)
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

        // Fast non-interactive check (`claude auth status` prints JSON)
        let authCheck = runner.run(
            executablePath: binaryPath,
            arguments: ["auth", "status"],
            timeoutSeconds: 8
        )
        let auth = ClaudeParser.parseAuthStatus(authCheck.stdout)
        let authText = authCheck.combinedOutput.lowercased()
        if auth?.loggedIn == false
            || authText.contains("\"loggedin\": false")
            || authText.contains("\"loggedin\":false")
            || authText.contains("not logged in") {
            return notLoggedInSnapshot()
        }
        if let provider = auth?.apiProvider, !provider.isEmpty, provider.lowercased() != "firstparty" {
            return AgentUsageSnapshot(
                agent: .claude,
                state: .error,
                detailMessage: "\(provider) 경유 로그인에서는 Claude 구독 사용량 한도를 조회할 수 없습니다."
            )
        }

        try? FileManager.default.createDirectory(at: workingDirectory, withIntermediateDirectories: true)

        // Interaction state for the PTY session
        var trustFirstSeenAt: TimeInterval?
        var lastTrustKeyAt: TimeInterval = -10
        var trustDownPresses = 0
        var trustGaveUp = false
        var promptReadySince: TimeInterval?
        var usageSentAt: TimeInterval?
        var lastParseSignature = ""
        var parseStableSince: TimeInterval = 0

        // Run interactive `/usage` via PTY. No prompt of ours reaches the model; note that Claude Code's
        // `/usage` page itself reads limits from a 1-token "quota" request (observed in 2.1.x).
        let result = runner.runInteractivePTY(
            executablePath: binaryPath,
            arguments: [],
            workingDirectory: workingDirectory,
            timeoutSeconds: 30
        ) { screen, elapsed in
            if ClaudeParser.looksLoggedOut(screen) {
                return .finish
            }

            guard usageSentAt != nil else {
                if ClaudeParser.isTrustPrompt(screen) {
                    // Our own empty folder: accept the trust dialog once (Claude Code then remembers it).
                    promptReadySince = nil
                    let firstSeen = trustFirstSeenAt ?? elapsed
                    trustFirstSeenAt = firstSeen
                    // Keys sent while the dialog is still mounting get lost or reset the selection.
                    guard elapsed - firstSeen >= 0.6, elapsed - lastTrustKeyAt >= 0.4 else {
                        return .wait
                    }
                    lastTrustKeyAt = elapsed
                    if ClaudeParser.trustSelectionIsYes(screen) {
                        trustFirstSeenAt = elapsed + 5  // give the dialog time to close before retrying
                        return .send("\r")
                    }
                    guard trustDownPresses < 3 else {
                        trustGaveUp = true
                        return .finish
                    }
                    trustDownPresses += 1
                    return .send("\u{1B}[B")  // arrow down → "Yes, I trust this folder"
                }

                // Type the command only once the input box is up (startup time varies with plugins/MCP).
                let forceSend = elapsed > 12
                if ClaudeParser.isPromptReady(screen) || forceSend {
                    let since = promptReadySince ?? elapsed
                    promptReadySince = since
                    if elapsed - since >= 0.4 || forceSend {
                        usageSentAt = elapsed
                        return .send("/usage\r")
                    }
                }
                return .wait
            }

            if let parsed = ClaudeParser.parseUsageOutput(screen) {
                // Rows can arrive in more than one frame (per-model/credit rows after the main limits),
                // so stop once the parsed result has stopped changing.
                let signature = parsed.windows.map { "\($0.id)=\($0.usedPercent)" }.joined(separator: ",")
                    + "|" + (parsed.credit?.balanceText ?? "")
                if signature != lastParseSignature {
                    lastParseSignature = signature
                    parseStableSince = elapsed
                }
                let stableFor = elapsed - parseStableSince
                // While the panel says "Refreshing usage…", later rows (per-model, credits) are still coming.
                let stillLoading = ClaudeParser.isUsageLoading(screen)
                if parsed.windows.count >= 2 && stableFor >= 1.0 && !stillLoading { return .finish }
                return stableFor >= (stillLoading ? 8.0 : 2.5) ? .finish : .wait
            }
            if ClaudeParser.showsNoUsageLimits(screen) || ClaudeParser.usageLoadError(screen) != nil {
                return .finish
            }
            return .wait
        }

        let screen = result.stdout
        saveDebugCapture(result)

        if ClaudeParser.looksLoggedOut(screen) {
            return notLoggedInSnapshot()
        }

        if let parsed = ClaudeParser.parseUsageOutput(screen) {
            return AgentUsageSnapshot(
                agent: .claude,
                state: .ready,
                planName: parsed.planName ?? ClaudeParser.planName(fromSubscriptionType: auth?.subscriptionType),
                windows: parsed.windows,
                credit: parsed.credit,
                sourceDescription: "claude CLI (/usage)",
                updatedAt: Date()
            )
        }

        let message: String
        if trustGaveUp || ClaudeParser.isTrustPrompt(screen) || ClaudeParser.isUntrustedExit(screen) {
            message = "Claude Code 폴더 신뢰 확인을 통과하지 못했습니다. 터미널에서 `cd \"\(workingDirectory.path)\" && claude` 실행 후 'Yes, I trust this folder'를 선택해 주세요."
        } else if ClaudeParser.showsNoUsageLimits(screen) {
            message = "현재 로그인 방식에서는 Claude Code가 사용량 한도를 보여주지 않습니다 (API 키/종량제 조직 계정 등). claude.ai/settings/usage에서 확인해 주세요."
        } else if let loadError = ClaudeParser.usageLoadError(screen) {
            message = loadError.contains("rate limited")
                ? "Claude 사용량 조회가 일시적으로 제한되었습니다. 잠시 후 다시 시도해 주세요."
                : "Claude Code가 사용량 데이터를 불러오지 못했습니다. 네트워크 상태를 확인해 주세요."
        } else if usageSentAt == nil {
            message = result.timedOut
                ? "claude CLI가 입력 대기 상태가 되지 않았습니다 (시간 초과). 터미널에서 `claude` 실행 시 뜨는 안내 화면이 있는지 확인해 주세요."
                : "claude CLI가 시작 직후 종료되었습니다 (exit \(result.exitCode))."
        } else if result.timedOut {
            message = "claude CLI 응답 시간 초과. 터미널에서 `claude` 실행 후 `/usage`가 열리는지 확인해 주세요."
        } else {
            message = "claude `/usage` 출력을 파싱하지 못했습니다. 화면 캡처: \(ClaudeProvider.debugCaptureURL.path)"
        }

        return AgentUsageSnapshot(agent: .claude, state: .error, detailMessage: message)
    }

    private func notLoggedInSnapshot() -> AgentUsageSnapshot {
        AgentUsageSnapshot(
            agent: .claude,
            state: .notLoggedIn,
            detailMessage: "터미널에서 `claude login`으로 로그인해 주세요."
        )
    }

    private func saveDebugCapture(_ result: CommandResult) {
        let url = ClaudeProvider.debugCaptureURL
        let readableRaw = result.rawOutput
            .replacingOccurrences(of: "\u{1B}", with: "\\e")
            .replacingOccurrences(of: "\r", with: "\\r")
        let text = """
        captured: \(ISO8601DateFormatter().string(from: Date()))
        exitCode: \(result.exitCode)  timedOut: \(result.timedOut)

        ===== screen =====
        \(result.stdout)

        ===== raw (ESC shown as \\e) =====
        \(readableRaw)

        """
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? text.write(to: url, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
