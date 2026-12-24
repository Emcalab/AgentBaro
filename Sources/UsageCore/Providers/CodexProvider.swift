import Foundation

public struct CodexProvider: AgentProvider {
    private static let ioQueue = DispatchQueue(
        label: "dev.agentbaro.provider.codex",
        qos: .utility,
        attributes: .concurrent
    )

    /// Read at most the trailing 128 KB of a session JSONL file to avoid multi-hundred-MB spikes.
    private static let maxTailReadBytes: UInt64 = 128 * 1024
    /// When the `codex` CLI binary is missing, ignore local sessions older than 24 hours.
    private static let uninstalledSessionMaxAge: TimeInterval = 24 * 3600

    public let kind: AgentKind = .codex
    private let runner: CommandRunner
    private let codexHomeURL: URL
    private let workingDirectory: URL

    public init(
        runner: CommandRunner = .shared,
        codexHomeURL: URL? = nil,
        workingDirectory: URL? = nil
    ) {
        self.runner = runner
        self.codexHomeURL = codexHomeURL ?? CodexProvider.defaultCodexHomeURL
        self.workingDirectory = workingDirectory ?? CodexProvider.defaultWorkingDirectory
    }

    public static var defaultCodexHomeURL: URL {
        if let envHome = ProcessInfo.processInfo.environment["CODEX_HOME"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !envHome.isEmpty {
            return URL(fileURLWithPath: envHome, isDirectory: true)
        }
        return URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".codex", isDirectory: true)
    }

    /// Dedicated empty folder so Codex CLI never starts in `/` when AgentBaro is launched from Finder.
    public static var defaultWorkingDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport
            .appendingPathComponent("AgentBaro", isDirectory: true)
            .appendingPathComponent("CodexWorkspace", isDirectory: true)
    }

    public func fetchUsage() async -> AgentUsageSnapshot {
        await withCheckedContinuation { continuation in
            Self.ioQueue.async {
                continuation.resume(returning: self.collectSync())
            }
        }
    }

    private func collectSync() -> AgentUsageSnapshot {
        let fm = FileManager.default
        let binaryPath = runner.findBinary(named: kind.cliBinaryName)

        if let binaryPath {
            try? fm.createDirectory(
                at: workingDirectory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )

            // 1. Primary: live zero-token 2-step JSON-RPC query via `codex app-server --listen stdio://`.
            // Always try RPC directly (supports Keychain-backed auth even without `~/.codex/auth.json`).
            let initReq = Self.jsonRPCString([
                "jsonrpc": "2.0",
                "id": 1,
                "method": "initialize",
                "params": [
                    "clientInfo": [
                        "name": "agentbaro",
                        "version": AppMetadata.version
                    ]
                ]
            ])
            let initializedNotif = Self.jsonRPCString([
                "jsonrpc": "2.0",
                "method": "initialized",
                "params": [String: String]()
            ])
            let rateLimitsReq = Self.jsonRPCString([
                "jsonrpc": "2.0",
                "id": 2,
                "method": "account/rateLimits/read",
                "params": [String: String]()
            ])

            let rpcResult = runner.runJSONRPCStaged(
                executablePath: binaryPath,
                arguments: ["app-server", "--listen", "stdio://"],
                steps: [
                    CommandRunner.JSONRPCStep(messages: [initReq], expectResponseID: 1),
                    CommandRunner.JSONRPCStep(messages: [initializedNotif, rateLimitsReq], expectResponseID: 2)
                ],
                workingDirectory: workingDirectory,
                timeoutSeconds: 10
            )

            // Parse positive stdout payload FIRST before checking stderr for logged-out text.
            if let parsed = CodexParser.parseAppServerRateLimits(rpcResult.stdout, expectedID: 2) {
                return makeSnapshot(from: parsed, source: "codex app-server", updatedAt: Date(), isStale: false)
            }

            if CodexParser.looksLoggedOut(rpcResult.combinedOutput) {
                return AgentUsageSnapshot(agent: .codex, state: .notLoggedIn)
            }

            // 2. Offline fallback (lazy — only read `~/.codex/sessions` if live `app-server` failed
            //    and the recorded session is recent enough to avoid masking errors with months-old logs).
            if let session = readLatestSessionUsage() {
                let recordedAt = session.recordedAt ?? session.fileDate
                if Date().timeIntervalSince(recordedAt) < UsageCollector.defaultMaxStaleAge {
                    return makeSnapshot(
                        from: session.parsed,
                        source: "local-codex-sessions",
                        updatedAt: recordedAt,
                        isStale: true,
                        diagnostic: .offlineLocalSession
                    )
                }
            }

            let authFile = codexHomeURL.appendingPathComponent("auth.json")
            if !fm.fileExists(atPath: authFile.path) && !rpcResult.timedOut {
                return AgentUsageSnapshot(agent: .codex, state: .notLoggedIn)
            }

            return AgentUsageSnapshot(
                agent: .codex,
                state: .error,
                diagnostic: rpcResult.timedOut ? .timeout : .parseFailed
            )
        }

        // 3. No `codex` CLI binary in PATH: show recent local session data if fresh (< 24h),
        // otherwise report `.notInstalled` so uninstalled CLIs don't show months-old quotas.
        if let session = readLatestSessionUsage() {
            let recordedAt = session.recordedAt ?? session.fileDate
            if Date().timeIntervalSince(recordedAt) < Self.uninstalledSessionMaxAge {
                let stale = Date().timeIntervalSince(recordedAt) >= 900
                return makeSnapshot(
                    from: session.parsed,
                    source: "local-codex-sessions",
                    updatedAt: recordedAt,
                    isStale: stale,
                    diagnostic: stale ? .offlineLocalSession : nil
                )
            }
        }

        let authFile = codexHomeURL.appendingPathComponent("auth.json")
        if fm.fileExists(atPath: authFile.path) {
            return AgentUsageSnapshot(
                agent: .codex,
                state: .error,
                diagnostic: .codexNoSessions
            )
        }

        return AgentUsageSnapshot(
            agent: .codex,
            state: .notInstalled
        )
    }

    private func makeSnapshot(
        from parsed: CodexParser.ParsedCodexUsage,
        source: String,
        updatedAt: Date,
        isStale: Bool,
        diagnostic: UsageDiagnostic? = nil
    ) -> AgentUsageSnapshot {
        AgentUsageSnapshot(
            agent: .codex,
            state: .ready,
            planName: parsed.planName,
            windows: parsed.windows,
            credit: parsed.credit,
            diagnostic: diagnostic,
            sourceDescription: source,
            updatedAt: updatedAt,
            isStale: isStale
        )
    }

    private func readLatestSessionUsage() -> (parsed: CodexParser.ParsedCodexUsage, recordedAt: Date?, fileDate: Date)? {
        let sessionsDir = codexHomeURL.appendingPathComponent("sessions")
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: sessionsDir,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        var files: [(url: URL, modDate: Date)] = []
        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension == "jsonl" else { continue }
            guard let values = try? fileURL.resourceValues(
                forKeys: [.contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey]
            ),
                  values.isRegularFile == true,
                  values.isSymbolicLink != true else {
                continue
            }
            let modDate = values.contentModificationDate ?? .distantPast
            files.append((fileURL, modDate))
        }

        files.sort { $0.modDate > $1.modDate }

        for item in files.prefix(8) {
            guard let tailText = readFileTail(at: item.url, maxBytes: Self.maxTailReadBytes),
                  let parsed = CodexParser.parseSessionJSONLWithTimestamp(tailText) else {
                continue
            }
            return (parsed.usage, parsed.recordedAt, item.modDate)
        }
        return nil
    }

    private func readFileTail(at url: URL, maxBytes: UInt64) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        let fileSize: UInt64
        do {
            fileSize = try handle.seekToEnd()
        } catch {
            return nil
        }

        let startOffset = fileSize > maxBytes ? (fileSize - maxBytes) : 0
        do {
            try handle.seek(toOffset: startOffset)
            let data = try handle.readToEnd() ?? Data()
            return String(decoding: data, as: UTF8.self)
        } catch {
            return nil
        }
    }

    private static func jsonRPCString(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }
}
