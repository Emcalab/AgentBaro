import Darwin
import Foundation

public struct ClaudeProvider: AgentProvider {
    private static let ioQueue = DispatchQueue(
        label: "dev.agentbaro.provider.claude",
        qos: .utility,
        attributes: .concurrent
    )

    public let kind: AgentKind = .claude
    private let runner: CommandRunner
    private let workingDirectory: URL
    private let enableDebugCapture: Bool

    public init(
        runner: CommandRunner = .shared,
        workingDirectory: URL? = nil,
        enableDebugCapture: Bool? = nil
    ) {
        self.runner = runner
        self.workingDirectory = workingDirectory ?? ClaudeProvider.defaultWorkingDirectory
        self.enableDebugCapture = enableDebugCapture
            ?? (ProcessInfo.processInfo.environment["AGENTBARO_DEBUG_CAPTURE"] == "1")
    }

    /// Dedicated, empty folder the CLI is started in so Claude Code never launches in `/`.
    public static var defaultWorkingDirectory: URL {
        agentBaroSupportDirectory.appendingPathComponent("ClaudeWorkspace", isDirectory: true)
    }

    /// Optional redacted PTY capture, written ONLY when `AGENTBARO_DEBUG_CAPTURE=1` is explicitly enabled.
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
        await withCheckedContinuation { continuation in
            Self.ioQueue.async {
                continuation.resume(returning: self.collectSync())
            }
        }
    }

    private func collectSync() -> AgentUsageSnapshot {
        guard let binaryPath = runner.findBinary(named: kind.cliBinaryName) else {
            return AgentUsageSnapshot(agent: .claude, state: .notInstalled)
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
            || (auth?.loggedIn != true && (
                authText.contains("\"loggedin\": false")
                || authText.contains("\"loggedin\":false")
                || authText.contains("not logged in")
            )) {
            return AgentUsageSnapshot(agent: .claude, state: .notLoggedIn)
        }
        if let provider = auth?.apiProvider, !provider.isEmpty, provider.lowercased() != "firstparty" {
            return AgentUsageSnapshot(
                agent: .claude,
                state: .error,
                diagnostic: .unsupportedProvider(provider: provider)
            )
        }

        let fm = FileManager.default
        try? fm.createDirectory(
            at: workingDirectory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        // Interaction state for the PTY session (operates strictly on active visible viewport).
        var sawTrustPrompt = false
        var promptReadySince: TimeInterval?
        var usageSentAt: TimeInterval?
        var lastParseSignature = ""
        var parseStableSince: TimeInterval = 0
        var bestParsed: ClaudeParser.ParsedClaudeUsage?

        let childEnv: [String: String] = [
            "DISABLE_AUTOUPDATER": "1",
            "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1"
        ]

        let result = runner.runInteractivePTY(
            executablePath: binaryPath,
            arguments: [],
            workingDirectory: workingDirectory,
            extraEnvironment: childEnv,
            stripEnvironmentKeys: ["CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT"],
            timeoutSeconds: 30
        ) { visibleScreen, elapsed in
            // If `claude auth status` already confirmed login, don't let loose screen warnings abort early.
            if auth?.loggedIn != true && ClaudeParser.looksLoggedOut(visibleScreen) {
                return .finish
            }

            guard usageSentAt != nil else {
                // Security policy: NEVER auto-approve folder trust dialogs. Surface a clear localized prompt.
                if ClaudeParser.isTrustPrompt(visibleScreen) {
                    sawTrustPrompt = true
                    return .finish
                }

                // Only submit `/usage\r` when a genuine framed REPL prompt is confirmed on screen.
                if ClaudeParser.isPromptReady(visibleScreen) {
                    let since = promptReadySince ?? elapsed
                    promptReadySince = since
                    if elapsed - since >= 0.4 {
                        usageSentAt = elapsed
                        return .send("/usage\r")
                    }
                } else {
                    promptReadySince = nil
                }
                return .wait
            }

            if let parsed = ClaudeParser.parseUsageOutput(visibleScreen) {
                bestParsed = parsed
                // Include resetDescription so finishing waits for reset lines to land too.
                let signature = parsed.windows
                    .map { "\($0.id)=\($0.usedPercent)|\($0.resetDescription ?? "")" }
                    .joined(separator: ",")
                    + "|" + (parsed.credit?.balanceText ?? "")
                if signature != lastParseSignature {
                    lastParseSignature = signature
                    parseStableSince = elapsed
                }
                let stableFor = elapsed - parseStableSince
                let stillLoading = ClaudeParser.isUsageLoading(visibleScreen)
                if parsed.windows.count >= 2 && stableFor >= 1.0 && !stillLoading {
                    return .finish
                }
                return stableFor >= (stillLoading ? 8.0 : 2.5) ? .finish : .wait
            }
            if ClaudeParser.showsNoUsageLimits(visibleScreen) || ClaudeParser.usageLoadError(visibleScreen) != nil {
                return .finish
            }
            return .wait
        }

        let screen = result.stdout
        if enableDebugCapture {
            saveRedactedDebugCapture(result)
        }

        // Prefer structured parsed usage FIRST before falling back to heuristic logged-out text.
        if let parsed = ClaudeParser.parseUsageOutput(screen) ?? bestParsed {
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

        if auth?.loggedIn != true && ClaudeParser.looksLoggedOut(screen) {
            return AgentUsageSnapshot(agent: .claude, state: .notLoggedIn)
        }

        let diagnostic: UsageDiagnostic
        if sawTrustPrompt || ClaudeParser.isTrustPrompt(screen) || ClaudeParser.isUntrustedExit(screen) {
            diagnostic = .trustRequired(workspacePath: ParserHelpers.abbreviateHomePath(workingDirectory.path))
        } else if ClaudeParser.showsNoUsageLimits(screen) {
            diagnostic = .noUsageLimits
        } else if let loadError = ClaudeParser.usageLoadError(screen) {
            diagnostic = loadError.contains("rate limited") ? .rateLimited : .loadFailed
        } else if usageSentAt == nil {
            diagnostic = result.timedOut
                ? .promptNotReady
                : .exitedEarly(code: result.exitCode, bySignal: result.terminatedBySignal)
        } else if result.timedOut {
            diagnostic = .timeout
        } else {
            diagnostic = .parseFailed
        }

        return AgentUsageSnapshot(agent: .claude, state: .error, diagnostic: diagnostic)
    }

    private func saveRedactedDebugCapture(_ result: CommandResult) {
        let url = ClaudeProvider.debugCaptureURL
        let dir = url.deletingLastPathComponent()
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)

        let readableRaw = result.rawOutput
            .replacingOccurrences(of: "\u{1B}", with: "\\e")
            .replacingOccurrences(of: "\r", with: "\\r")
        let rawText = """
        captured: \(ISO8601DateFormatter().string(from: Date()))
        exitCode: \(result.exitCode)  timedOut: \(result.timedOut)

        ===== screen =====
        \(result.stdout)

        ===== raw (ESC shown as \\e) =====
        \(readableRaw)

        """
        let redacted = ParserHelpers.redactSensitiveText(rawText)
        let data = Data(redacted.utf8)

        // Create directly with 0o600 permissions (zero 0o644 window) and atomically rename.
        let tempURL = dir.appendingPathComponent(".claude-last.tmp.\(UUID().uuidString)")
        let fd = Darwin.open(tempURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return }
        var ok = true
        data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var offset = 0
            while offset < rawBuffer.count {
                let n = Darwin.write(fd, base.advanced(by: offset), rawBuffer.count - offset)
                if n < 0 {
                    if errno == EINTR { continue }
                    ok = false
                    break
                }
                offset += n
            }
        }
        _ = Darwin.close(fd)
        if ok && Darwin.rename(tempURL.path, url.path) == 0 {
            return
        }
        try? fm.removeItem(at: tempURL)
    }
}
