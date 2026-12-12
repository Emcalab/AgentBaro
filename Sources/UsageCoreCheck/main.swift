import Foundation
import UsageCore

enum SelfTestFailure: Error, CustomStringConvertible {
    case assertionFailed(String)

    var description: String {
        switch self {
        case .assertionFailed(let message): return message
        }
    }
}

func assertEqual<T: Equatable>(_ actual: T, _ expected: T, _ label: String) throws {
    if actual != expected {
        throw SelfTestFailure.assertionFailed("\(label): expected \(expected), got \(actual)")
    }
}

func assertTrue(_ condition: Bool, _ label: String) throws {
    if !condition {
        throw SelfTestFailure.assertionFailed("\(label): condition was false")
    }
}

@main
struct UsageCoreCheckMain {
    static func main() async {
        let args = CommandLine.arguments
        if args.contains("--live") {
            let collector = UsageCollector()
            let snapshot = await collector.refreshAll()
            for item in snapshot.snapshots {
                print("[\(item.agent.displayName)] state=\(item.state.rawValue) plan=\(item.planName ?? "-") windows=\(item.windows.count) source=\(item.sourceDescription ?? "-")")
                for w in item.windows {
                    print("   - \(w.label): \(Int(round(w.usedPercent)))% used (reset: \(w.resetsAt?.description ?? w.resetDescription ?? "-"))")
                }
                if let c = item.credit {
                    print("   - credit: \(c.label) = \(c.balanceText)")
                }
                if let msg = item.detailMessage {
                    print("   - detail: \(msg)")
                }
            }
            return
        }

        let tests: [(String, () async throws -> Void)] = [
            ("ANSIStripper removes color and cursor codes", testANSIStripper),
            ("Codex session JSONL parses rate limits and credits", testCodexSessionJSONL),
            ("Codex CLI status converts left percentage to used percentage", testCodexCLIStatus),
            ("Claude usage parser extracts windows and extra credits", testClaudeUsage),
            ("Claude logged-out detection identifies login prompts", testClaudeLoggedOut),
            ("Antigravity usage parser extracts remaining quota and credits", testAntigravityUsage),
            ("CacheStore atomic save and load round-trip", testCacheStoreRoundTrip),
            ("UsageCollector preserves stale cache on transient error", testStaleCacheFallback),
            ("Localization returns distinct strings across languages", testLocalization),
            ("AppMetadata exposes v1.0.0 and MIT License", testAppMetadata)
        ]

        var passed = 0
        for (name, testFn) in tests {
            do {
                try await testFn()
                print("PASS: \(name)")
                passed += 1
            } catch {
                fputs("FAIL: \(name) -> \(error)\n", stderr)
                exit(1)
            }
        }
        print("\nAll \(passed)/\(tests.count) checks passed.")
    }

    static func testANSIStripper() throws {
        let raw = "\u{001B}[32mCurrent session\u{001B}[0m: \u{001B}[1;33m42% used\u{001B}[0m\r\n"
        try assertEqual(ANSIStripper.strip(raw), "Current session: 42% used\n", "ANSI strip")
    }

    static func testCodexSessionJSONL() throws {
        let jsonl = """
        {"timestamp":"2026-12-12T10:00:00Z","type":"event_msg","payload":{"type":"user_message"}}
        {"timestamp":"2026-12-12T10:05:00Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":34.5,"window_minutes":300,"resets_at":1797100000},"secondary":{"used_percent":62.0,"window_minutes":10080,"resets_at":1797600000},"credits":{"has_credits":true,"unlimited":false,"balance":"$25.00"},"plan_type":"plus"}}}
        """
        let parsed = CodexParser.parseSessionJSONL(jsonl)
        try assertTrue(parsed != nil, "parsed != nil")
        try assertEqual(parsed?.planName, "Plus", "planName")
        try assertEqual(parsed?.windows.count, 2, "windows count")
        try assertEqual(parsed?.windows[0].usedPercent, 34.5, "primary used")
        try assertEqual(parsed?.windows[0].label, "5시간 세션", "primary label")
        try assertEqual(parsed?.windows[1].usedPercent, 62.0, "secondary used")
        try assertEqual(parsed?.windows[1].label, "7일 한도", "secondary label")
        try assertEqual(parsed?.credit?.balanceText, "$25.00", "credit balance")
    }

    static func testCodexCLIStatus() throws {
        let output = """
        Plan: Pro
        5h limit: 75% left (resets in 2h 15m)
        Weekly limit: 40% left (resets Oct 12)
        """
        let parsed = CodexParser.parseCLIStatusOutput(output)
        try assertTrue(parsed != nil, "parsed != nil")
        try assertEqual(parsed?.planName, "Pro", "planName")
        try assertEqual(parsed?.windows.count, 2, "windows count")
        try assertEqual(parsed?.windows[0].usedPercent, 25, "5h used")
        try assertEqual(parsed?.windows[0].resetDescription, "2h 15m", "5h reset")
        try assertEqual(parsed?.windows[1].usedPercent, 60, "weekly used")
    }

    static func testClaudeUsage() throws {
        let output = """
        Claude Max Subscription
        Current session
        ████████░░░░ 68% used
        Resets in 1h 40m

        Current week (all models)
        ███░░░░░░░░░ 24% used
        Resets Mon 09:00

        Extra usage
        $12.50 / $50.00
        """
        let parsed = ClaudeParser.parseUsageOutput(output)
        try assertTrue(parsed != nil, "parsed != nil")
        try assertEqual(parsed?.planName, "Max", "planName")
        try assertEqual(parsed?.windows.count, 2, "windows count")
        try assertEqual(parsed?.windows[0].usedPercent, 68, "session used")
        try assertEqual(parsed?.windows[0].resetDescription, "1h 40m", "session reset")
        try assertEqual(parsed?.windows[1].usedPercent, 24, "weekly used")
        try assertEqual(parsed?.credit?.balanceText, "$12.50 / $50.00", "credit")
    }

    static func testClaudeLoggedOut() throws {
        try assertTrue(ClaudeParser.looksLoggedOut("Error: Not logged in. Please run `claude login`."), "logged out")
        try assertTrue(!ClaudeParser.looksLoggedOut("Current session: 12% used"), "logged in")
    }

    static func testAntigravityUsage() throws {
        let jsonOutput = """
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":0.955,"reset_time":"2026-12-19T11:35:15Z"},{"id":"gemini-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":0.84,"reset_time":"2026-12-12T16:35:15Z"}]},{"name":"Claude and GPT models","buckets":[{"id":"3p-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":1}]}]}}}
        """
        let parsed = AntigravityParser.parseUsageJSON(jsonOutput)
        try assertTrue(parsed != nil, "parsed != nil")
        try assertEqual(parsed?.windows.count, 3, "windows count")
        try assertEqual(parsed?.windows[0].label, "Gemini · 5시간", "first label")
        try assertTrue(abs((parsed?.windows[0].usedPercent ?? 0) - 16.0) < 0.01, "5h used ~16%")
        try assertTrue(parsed?.windows[0].resetsAt != nil, "reset date parsed")
        try assertEqual(parsed?.windows[1].label, "Gemini · 주간", "second label")
        try assertEqual(parsed?.windows[2].label, "Claude/GPT · 5시간", "third label")
        try assertEqual(parsed?.windows[2].usedPercent, 0, "unused 3p")
    }

    static func testCacheStoreRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentBaroTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = CacheStore(fileURL: tempDir.appendingPathComponent("status.json"))
        let snapshot = UsageStoreSnapshot(
            snapshots: [
                AgentUsageSnapshot(
                    agent: .codex,
                    state: .ready,
                    planName: "Plus",
                    windows: [UsageWindow(id: "5h", label: "5시간 세션", usedPercent: 45)],
                    updatedAt: Date(timeIntervalSince1970: 1_797_000_000)
                )
            ],
            lastUpdatedAt: Date(timeIntervalSince1970: 1_797_000_000)
        )

        try store.save(snapshot)
        let loaded = store.load()
        try assertEqual(loaded, snapshot, "cache round-trip")
    }

    static func testStaleCacheFallback() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentBaroCollector-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = CacheStore(fileURL: tempDir.appendingPathComponent("status.json"))
        let initial = UsageStoreSnapshot(snapshots: [
            AgentUsageSnapshot(
                agent: .claude,
                state: .ready,
                planName: "Pro",
                windows: [UsageWindow(id: "s", label: "5h", usedPercent: 30)]
            )
        ])
        try store.save(initial)

        struct FailingClaudeProvider: AgentProvider {
            let kind: AgentKind = .claude
            func fetchUsage() async -> AgentUsageSnapshot {
                AgentUsageSnapshot(agent: .claude, state: .error, detailMessage: "네트워크 오류")
            }
        }

        let collector = UsageCollector(providers: [FailingClaudeProvider()], cacheStore: store)
        let refreshed = await collector.refreshAll()

        try assertEqual(refreshed.snapshots.count, 1, "snapshot count")
        try assertEqual(refreshed.snapshots[0].state, .ready, "stale fallback state")
        try assertTrue(refreshed.snapshots[0].isStale, "isStale")
        try assertEqual(refreshed.snapshots[0].windows.first?.usedPercent, 30, "preserved percent")
    }

    static func testLocalization() throws {
        try assertEqual(L10n.badgeConnected(.en), "Connected", "en connected")
        try assertEqual(L10n.badgeConnected(.ko), "연결됨", "ko connected")
        try assertEqual(L10n.badgeConnected(.ja), "接続済み", "ja connected")
        try assertEqual(L10n.badgeConnected(.zh), "已连接", "zh connected")
        let win = UsageWindow(id: "agy-gemini-5h", label: "fallback", usedPercent: 16)
        try assertEqual(L10n.localizedWindowLabel(win, .en), "Gemini · 5h", "en window")
        try assertEqual(L10n.localizedWindowLabel(win, .ko), "Gemini · 5시간", "ko window")
    }

    static func testAppMetadata() throws {
        try assertEqual(AppMetadata.appName, "AgentBaro", "appName")
        try assertEqual(AppMetadata.version, "1.0.0", "version")
        try assertEqual(AppMetadata.author, "Emcalab", "author")
        try assertEqual(AppMetadata.licenseName, "MIT License", "license")
        try assertTrue(AppMetadata.mitLicenseText.contains("Copyright (c) 2026 Emcalab"), "mit copyright")
        try assertEqual(L10n.aboutMenu(.en), "About AgentBaro", "en about")
        try assertEqual(L10n.aboutMenu(.ko), "AgentBaro 정보", "ko about")
    }
}
