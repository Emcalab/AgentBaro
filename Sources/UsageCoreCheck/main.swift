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
            print("\nClaude PTY capture: \(ClaudeProvider.debugCaptureURL.path)")
            return
        }

        let tests: [(String, () async throws -> Void)] = [
            ("ANSIStripper removes color and cursor codes", testANSIStripper),
            ("Codex app-server JSON-RPC parses live limits and reset coupons", testCodexAppServerRateLimits),
            ("Codex session JSONL parses rate limits and credits", testCodexSessionJSONL),
            ("Codex CLI status converts left percentage to used percentage", testCodexCLIStatus),
            ("Claude usage parser extracts windows and extra credits", testClaudeUsage),
            ("Claude logged-out detection identifies login prompts", testClaudeLoggedOut),
            ("TerminalScreen restores cursor-positioned spacing", testTerminalScreenCursorPositioning),
            ("TerminalScreen applies in-place repaints and alternate screen", testTerminalScreenRepaint),
            ("Claude parser handles a real Claude Code 2.1 PTY capture", testClaudeRealPTYCapture),
            ("Claude trust dialog / prompt detection", testClaudeTrustPrompt),
            ("Claude auth status JSON parsing", testClaudeAuthStatus),
            ("Claude per-model rows (e.g. Fable) and usage credits", testClaudePerModelRows),
            ("Claude 2.1 /usage screen captured on a real account", testClaudeRealAccountScreen),
            ("Antigravity usage parser extracts remaining quota and credits", testAntigravityUsage),
            ("CacheStore atomic save and load round-trip", testCacheStoreRoundTrip),
            ("UsageCollector preserves stale cache on transient error", testStaleCacheFallback),
            ("Localization returns distinct strings across languages", testLocalization),
            ("AppMetadata exposes v1.0.1 and MIT License", testAppMetadata)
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

    static func testCodexAppServerRateLimits() throws {
        let rpcJSON = """
        {"id":2,"result":{"rateLimits":{"limitId":"codex","primary":{"usedPercent":100,"windowDurationMins":300,"resetsAt":1797687403},"secondary":{"usedPercent":46,"windowDurationMins":10080,"resetsAt":1798141011},"credits":{"hasCredits":false,"unlimited":false,"balance":"0"},"planType":"plus"},"rateLimitResetCredits":{"availableCount":1,"credits":[{"status":"available","title":"Full reset (Weekly + 5 hr)","expiresAt":1798261007}]}}}
        """
        let parsed = CodexParser.parseAppServerRateLimits(rpcJSON)
        try assertTrue(parsed != nil, "parsed != nil")
        try assertEqual(parsed?.planName, "Plus", "planName")
        try assertEqual(parsed?.windows.count, 2, "windows count")
        try assertEqual(parsed?.windows[0].usedPercent, 100, "primary 100%")
        try assertEqual(parsed?.windows[1].usedPercent, 46, "secondary 46%")
        try assertEqual(parsed?.credit?.label, "reset-coupon", "coupon label")
        try assertTrue(parsed?.credit?.balanceText.contains("1x Full reset") == true, "coupon summary")
        if let credit = parsed?.credit {
            try assertTrue(L10n.localizedCredit(credit, .en).hasPrefix("Free Reset Coupon:"), "en coupon")
            try assertTrue(L10n.localizedCredit(credit, .ko).hasPrefix("무료 리셋 쿠폰:"), "ko coupon")
        }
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

        let withZone = ClaudeParser.parseUsageOutput("""
        Current session
        ███▌ 31% used
        Resets 5:24am (Asia/Seoul)
        """)
        try assertEqual(withZone?.windows.first?.resetDescription, "5:24am (Asia/Seoul)", "reset keeps closing paren")
    }

    static func testTerminalScreenCursorPositioning() throws {
        // Claude Code 2.x draws gaps with cursor moves (CHA / CUD), not spaces or newlines.
        let raw = "\u{1B}[?1049h\u{1B}[1;1HCurrent\u{1B}[9Gsession\r\u{1B}[1B\u{1B}[3G31%\u{1B}[7Gused"
        try assertEqual(ANSIStripper.strip(raw).contains("Current session"), false, "stripper loses spacing (regression guard)")
        let screen = TerminalScreen.render(raw)
        try assertEqual(screen, "Current session\n  31% used", "rendered screen")
        let parsed = ClaudeParser.parseUsageOutput(raw)
        try assertEqual(parsed?.windows.first?.usedPercent, 31, "parsed from raw PTY bytes")
    }

    static func testTerminalScreenRepaint() throws {
        // Differential repaint: only the changed digit is rewritten in place.
        try assertEqual(TerminalScreen.render("31% used\u{1B}[1G32"), "32% used", "in-place repaint")
        // Erase line + cursor up repaint
        try assertEqual(TerminalScreen.render("old line\r\nsecond\u{1B}[1A\r\u{1B}[2Knew"), "new\nsecond", "cursor up + erase")
        // Text printed after leaving the alternate screen lands on the main screen.
        try assertEqual(
            TerminalScreen.render("\u{1B}[?1049hdialog\u{1B}[?1049lClaude Code didn't start"),
            "Claude Code didn't start",
            "alternate screen exit"
        )
        // Wide characters occupy two cells; positioning after them stays aligned.
        try assertEqual(TerminalScreen.render("한글\u{1B}[6Gx"), "한글 x", "wide chars")
    }

    static func testClaudeRealPTYCapture() throws {
        guard let data = Data(base64Encoded: claudeUsagePTYCapture) else {
            throw SelfTestFailure.assertionFailed("fixture base64 decode failed")
        }
        let raw = String(decoding: data, as: UTF8.self)
        // The old pipeline (strip escape codes) glued words together and found nothing.
        try assertTrue(ANSIStripper.strip(raw).contains("Currentsession"), "fixture really has glued words")
        let parsed = ClaudeParser.parseUsageOutput(raw)
        try assertTrue(parsed != nil, "parsed != nil")
        try assertEqual(parsed?.windows.count, 2, "windows count")
        try assertEqual(parsed?.windows[0].id, "claude-session", "session id")
        try assertEqual(parsed?.windows[0].usedPercent, 31, "session used")
        try assertEqual(parsed?.windows[0].resetDescription, "5:27am (UTC)", "session reset")
        try assertEqual(parsed?.windows[1].id, "claude-weekly", "weekly id")
        try assertEqual(parsed?.windows[1].usedPercent, 11, "weekly used")
        try assertEqual(parsed?.windows[1].resetDescription, "Dec 17, 10:57am (UTC)", "weekly reset")
    }

    static func testClaudeTrustPrompt() throws {
        let trustDefault = """
         Quick safety check: Is this a project you created or one you trust?
         ❯ No, exit
           Yes, I trust this folder
         enter to confirm · esc to cancel
        """
        try assertTrue(ClaudeParser.isTrustPrompt(trustDefault), "trust prompt detected")
        try assertTrue(!ClaudeParser.trustSelectionIsYes(trustDefault), "default selection is No")
        try assertTrue(!ClaudeParser.isPromptReady(trustDefault), "not ready while dialog open")

        let trustYes = trustDefault
            .replacingOccurrences(of: "❯ No, exit", with: "  No, exit")
            .replacingOccurrences(of: "  Yes, I trust", with: "❯ Yes, I trust")
        try assertTrue(ClaudeParser.trustSelectionIsYes(trustYes), "yes highlighted")
        try assertTrue(ClaudeParser.trustSelectionIsYes("Do you trust the files in this folder?\n ❯ 1. Yes, proceed\n   2. No, exit"), "legacy dialog")

        let repl = """
         ▐▛███▛█   Claude Code v2.1.346
        ────────────────────────────────
        ❯ Try "fix lint errors"
        ────────────────────────────────
        """
        try assertTrue(ClaudeParser.isPromptReady(repl), "REPL prompt ready")
        try assertTrue(ClaudeParser.isUntrustedExit("Claude Code didn't start because this folder isn't trusted."), "untrusted exit")
        try assertTrue(ClaudeParser.showsNoUsageLimits("No usage limits to show for this sign-in."), "no limits")
    }

    static func testClaudeAuthStatus() throws {
        let json = """
        {
          "loggedIn": true,
          "authMethod": "claude.ai",
          "apiProvider": "firstParty",
          "subscriptionType": "max",
          "planTier": "max_20x"
        }
        """
        let status = ClaudeParser.parseAuthStatus(json)
        try assertEqual(status?.loggedIn, true, "loggedIn")
        try assertEqual(status?.apiProvider, "firstParty", "apiProvider")
        try assertEqual(ClaudeParser.planName(fromSubscriptionType: status?.subscriptionType), "Max", "plan")
        try assertEqual(ClaudeParser.parseAuthStatus("{\"loggedIn\": false, \"authMethod\": \"none\"}")?.loggedIn, false, "logged out")
    }

    static func testClaudePerModelRows() throws {
        // Per-model row listed before the all-models row must not take its slot.
        let screen = """
        Current session
        ███▌ 31% used
        Resets 5:24am (Asia/Seoul)

        Current week (Fable only)
        ████ 40% used
        Resets Dec 17, 10:54am (Asia/Seoul)

        Current week (all models)
        █▌ 11% used
        Resets Dec 17, 10:54am (Asia/Seoul)

        Fable 5
        ██ 22% used

        Usage credits
        $4.20 of $50.00 used
        """
        let parsed = ClaudeParser.parseUsageOutput(screen)
        try assertEqual(parsed?.windows.map(\.id) ?? [], ["claude-session", "claude-model-weekly-fable", "claude-weekly", "claude-row-fable-5"], "window ids")
        try assertEqual(parsed?.windows[1].usedPercent, 40, "fable weekly used")
        try assertEqual(parsed?.windows[1].resetDescription, "Dec 17, 10:54am (Asia/Seoul)", "fable reset")
        try assertEqual(parsed?.windows[2].usedPercent, 11, "all-models weekly used")
        try assertEqual(parsed?.windows[3].label, "Fable 5", "generic row label")
        try assertEqual(parsed?.credit?.balanceText, "$4.20 of $50.00", "usage credits")
        if let fable = parsed?.windows[1] {
            try assertEqual(L10n.localizedWindowLabel(fable, .ko), "주간 (Fable)", "ko label")
            try assertEqual(L10n.localizedWindowLabel(fable, .en), "Weekly (Fable)", "en label")
        }
        // Attribution rows ("% of my usage") are not limits.
        try assertTrue(ClaudeParser.parseUsageOutput("Top MCP servers\ngithub 12% of my usage") == nil, "attribution ignored")
    }

    static func testClaudeRealAccountScreen() throws {
        // Rendered screen saved by AgentBaro on a real account; the panel was still refreshing.
        let screen = """
          Settings  Status   Config   Usage   Stats

          Current session
          ███▌ ┃                                             7% used
          Resets 5:20pm (Asia/Seoul) · 33m of 5h

          Current week (all models)
          ███████████████████████████▌              ┃        55% used
          Resets Dec 15 at 2pm (Asia/Seoul) · day 6 of 7

          Refreshing usage…

          Session
          Estimated cost:         $0.0000
          Total duration (API):   0s
        """
        let parsed = ClaudeParser.parseUsageOutput(screen)
        try assertEqual(parsed?.windows.count, 2, "windows count")
        try assertEqual(parsed?.windows[0].usedPercent, 7, "session used")
        try assertEqual(parsed?.windows[0].resetDescription, "5:20pm (Asia/Seoul)", "session reset")
        try assertEqual(parsed?.windows[1].usedPercent, 55, "weekly used")
        try assertEqual(parsed?.windows[1].resetDescription, "Dec 15 at 2pm (Asia/Seoul)", "weekly reset")
        try assertTrue(parsed?.credit == nil, "estimated cost is not a credit")
        try assertTrue(ClaudeParser.isUsageLoading(screen), "still refreshing")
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
        try assertEqual(AppMetadata.version, "1.0.1", "version")
        try assertEqual(AppMetadata.author, "Emcalab", "author")
        try assertEqual(AppMetadata.licenseName, "MIT License", "license")
        try assertTrue(AppMetadata.mitLicenseText.contains("Copyright (c) 2026 Emcalab"), "mit copyright")
        try assertEqual(L10n.aboutMenu(.en), "About AgentBaro", "en about")
        try assertEqual(L10n.aboutMenu(.ko), "AgentBaro 정보", "ko about")
    }
}

extension UsageCoreCheckMain {
    /// Raw PTY bytes from Claude Code 2.1.346 `/usage` (40x120, mock account: 31% session, 11% weekly).
    /// Gaps are drawn with cursor moves, so `ANSIStripper` turns "Current session" into "Currentsession".
    static let claudeUsagePTYCapture = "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"
}
