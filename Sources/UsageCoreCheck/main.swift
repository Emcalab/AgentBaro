import Darwin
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

func writeExecutableScript(_ content: String, at url: URL) throws {
    try content.write(to: url, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
}

@main
struct UsageCoreCheckMain {
    static func main() async {
        let args = CommandLine.arguments
        if args.contains("--live") {
            let collector = UsageCollector()
            let snapshot = await collector.refreshAll(clearBinaryCache: true)
            for item in snapshot.snapshots {
                print("[\(item.agent.displayName)] state=\(item.state.rawValue) plan=\(item.planName ?? "-") windows=\(item.windows.count) source=\(item.sourceDescription ?? "-") stale=\(item.isStale)")
                for w in item.windows {
                    print("   - \(L10n.localizedWindowLabel(w, .en)): \(Int(round(w.usedPercent.safePercent)))% used (reset: \(w.resetsAt?.description ?? w.resetDescription ?? "-"))")
                }
                if let c = item.credit {
                    print("   - credit: \(L10n.localizedCredit(c, .en))")
                }
                if let diag = item.diagnostic {
                    print("   - diagnostic: \(L10n.diagnosticMessage(diag, agent: item.agent, .en))")
                }
            }
            return
        }

        let tests: [(String, () async throws -> Void)] = [
            // Unit & parser checks
            ("ANSIStripper removes color, cursor, charset, and OSC codes", testANSIStripper),
            ("Codex app-server JSON-RPC parses live limits and reset coupons", testCodexAppServerRateLimits),
            ("Codex app-server rejects huge numbers, NaN, and booleans without crashing", testCodexNumericSafety),
            ("Codex app-server handles multi-message NDJSON and ignores server requests", testCodexMultiMessageNDJSON),
            ("Codex session JSONL parses rate limits, credits, and event timestamp", testCodexSessionJSONL),
            ("Codex CLI status converts left %, deduplicates IDs, ignores context lines", testCodexCLIStatus),
            ("Claude usage parser extracts windows, credits, and newest-frame wins", testClaudeUsage),
            ("Claude logged-out detection identifies login prompts", testClaudeLoggedOut),
            ("Claude parser handles '11% used · 89% left' and stops reset scan at next section", testClaudeDirectionAndResetBoundary),
            ("TerminalScreen restores cursor-positioned spacing", testTerminalScreenCursorPositioning),
            ("TerminalScreen applies in-place repaints and alternate screen", testTerminalScreenRepaint),
            ("TerminalScreen CSI 3 J clears scrollback only, preserves visible grid", testTerminalScreenED3AndVisibleText),
            ("TerminalScreen incremental feed handles split CSI sequences and wide-char overwrite", testTerminalScreenIncrementalAndWideOverwrite),
            ("TerminalScreen isolates alternate-screen cursor from ESC 7/8", testTerminalScreenAlternateCursorIsolation),
            ("Claude parser handles a real Claude Code 2.1 PTY capture", testClaudeRealPTYCapture),
            ("Claude trust dialog / prompt detection rejects API-key dialogs", testClaudeTrustPrompt),
            ("Claude auth status JSON parsing (including Ultra & brace warnings)", testClaudeAuthStatus),
            ("Claude per-model rows (e.g. Fable) and usage credits", testClaudePerModelRows),
            ("Claude 2.1 /usage screen captured on a real account", testClaudeRealAccountScreen),
            ("Antigravity usage parser extracts remaining quota, groups, and dynamic labels", testAntigravityUsage),
            // Cache, Collector & Models checks
            ("UsageWindow clamps NaN/Inf on init and rejects non-finite JSON on decode", testUsageWindowNumericClamping),
            ("CacheStore atomic 0600 save, load round-trip, and lenient recovery", testCacheStoreRoundTripAndPermissions),
            ("CacheStore lenient recovery survives null/scalar corrupt items without ObjC crash", testCacheStoreCorruptScalarsSafe),
            ("UsageCollector preserves recent stale cache, expires old TTL, handles duplicate cache keys", testStaleCacheAndDuplicateKeys),
            ("UsageCollector does not overwrite fresher app-server cache with older local JSONL", testFresherCachePreservedOverOfflineFallback),
            ("UsageCollector does not mask non-transient errors with stale cache", testNonTransientErrorNotMasked),
            ("Localization covers all 4 languages, diagnostics, and dynamic durations", testLocalization),
            ("AppMetadata exposes v1.0.2 (3) and MIT License", testAppMetadata),
            ("Privacy helper abbreviates home paths and redacts emails/tokens", testPrivacyRedaction),
            // Black-box Fake-CLI E2E Process/PTY/JSON-RPC QA checks
            ("E2E: CommandRunner handles missing binary cleanly without hanging readers", testE2EMissingBinary),
            ("E2E: CommandRunner enforces bounded capture and timeout under output flood", testE2EOutputFloodBounded),
            ("E2E: CommandRunner survives immediate stdin close (SIGPIPE) and child exit", testE2ESIGPIPESurvival),
            ("E2E: CommandRunner terminates cleanly when child spawns background grandchild", testE2EGrandchildNoRace),
            ("E2E: CodexProvider 2-step JSON-RPC handshake + stderr noise + server ID collision", testE2ECodexFakeAppServer),
            ("E2E: AntigravityProvider parses stdout JSON despite stderr warning noise", testE2EAntigravityFakeCLI),
            ("E2E: ClaudeProvider never auto-accepts trust prompt and surfaces localized diagnostic", testE2EClaudeFakeTrustPrompt)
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

    // MARK: - Unit & Parser Checks

    static func testANSIStripper() throws {
        let raw = "\u{001B}[32mCurrent session\u{001B}[0m\u{001B}(B: \u{001B}[1;33m42% used\u{001B}[0m\u{001B}]0;Title\u{0007}\r\n"
        try assertEqual(ANSIStripper.strip(raw), "Current session: 42% used\n", "ANSI strip")
    }

    static func testCodexAppServerRateLimits() throws {
        let rpcJSON = """
        {"id":2,"result":{"rateLimits":{"limitId":"codex","primary":{"usedPercent":100,"windowDurationMins":300,"resetsAt":1797687403},"secondary":{"usedPercent":46,"windowDurationMins":10080,"resetsAt":1798141011},"credits":{"hasCredits":false,"unlimited":false,"balance":"0.00"},"planType":"plus"},"rateLimitResetCredits":{"availableCount":1,"credits":[{"status":"available","title":"Full reset (Weekly + 5 hr)","expiresAt":1798261007}]}}}
        """
        let parsed = CodexParser.parseAppServerRateLimits(rpcJSON, expectedID: 2)
        try assertTrue(parsed != nil, "parsed != nil")
        try assertEqual(parsed?.planName, "Plus", "planName")
        try assertEqual(parsed?.windows.count, 2, "windows count")
        try assertEqual(parsed?.windows[0].usedPercent, 100, "primary 100%")
        try assertEqual(parsed?.windows[0].durationMinutes, 300, "primary mins")
        try assertEqual(parsed?.windows[1].usedPercent, 46, "secondary 46%")
        try assertEqual(parsed?.credit?.label, "reset-coupon", "coupon label")
        try assertTrue(parsed?.credit?.balanceText.contains("1x Full reset") == true, "coupon summary")
        if let credit = parsed?.credit {
            try assertTrue(L10n.localizedCredit(credit, .en).hasPrefix("Free Reset Coupon:"), "en coupon")
            try assertTrue(L10n.localizedCredit(credit, .ko).hasPrefix("무료 리셋 쿠폰:"), "ko coupon")
        }
    }

    static func testCodexNumericSafety() throws {
        // Huge floats, booleans, and invalid timestamps must never crash `Int(...)` or produce NaN.
        let hostileJSON = """
        {"id":2,"result":{"rateLimits":{"primary":{"usedPercent":true,"windowDurationMins":1e100,"resetsAt":1e100},"secondary":{"usedPercent":42.5,"windowDurationMins":180,"resetsAt":1798141011000},"credits":{"hasCredits":true,"unlimited":false,"balance":25.5},"planType":"team_pro"}}}
        """
        let parsed = CodexParser.parseAppServerRateLimits(hostileJSON, expectedID: 2)
        try assertTrue(parsed != nil, "hostile JSON handled safely")
        // Boolean primary must be rejected; secondary survives with ms timestamp converted and 3h duration preserved.
        try assertEqual(parsed?.windows.count, 1, "boolean primary rejected")
        try assertEqual(parsed?.windows[0].usedPercent, 42.5, "secondary percent")
        try assertEqual(parsed?.windows[0].durationMinutes, 180, "3h duration preserved")
        try assertTrue(parsed?.windows[0].resetsAt != nil, "ms timestamp normalized")
        try assertEqual(parsed?.planName, "Team Pro", "plan name formatted cleanly")
        try assertEqual(parsed?.credit?.balanceText, "$25.50", "numeric credit balance parsed")
    }

    static func testCodexMultiMessageNDJSON() throws {
        let ndjson = """
        {"id":1,"result":{"serverInfo":{"name":"codex"}}}
        {"id":2,"method":"server/ping","params":{}}
        {"id":2,"result":{"rateLimits":{"primary":{"usedPercent":12,"windowDurationMins":300,"resetsAt":1797687403},"planType":"pro"}}}
        """
        let parsed = CodexParser.parseAppServerRateLimits(ndjson, expectedID: 2)
        try assertEqual(parsed?.windows.first?.usedPercent, 12, "matched real response id=2 ignoring server request")
        try assertEqual(parsed?.planName, "Pro", "plan")
    }

    static func testCodexSessionJSONL() throws {
        let jsonl = """
        {"timestamp":"2026-12-12T10:00:00Z","type":"event_msg","payload":{"type":"user_message"}}
        {"timestamp":"2026-12-12T10:05:00Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":34.5,"window_minutes":300,"resets_at":1797100000},"secondary":{"used_percent":62.0,"window_minutes":10080,"resets_at":1797600000},"credits":{"has_credits":true,"unlimited":false,"balance":"$25.00"},"plan_type":"plus"}}}
        """
        let session = CodexParser.parseSessionJSONLWithTimestamp(jsonl)
        try assertTrue(session != nil, "session != nil")
        try assertTrue(session?.recordedAt != nil, "recordedAt extracted")
        let parsed = session?.usage
        try assertEqual(parsed?.planName, "Plus", "planName")
        try assertEqual(parsed?.windows.count, 2, "windows count")
        try assertEqual(parsed?.windows[0].usedPercent, 34.5, "primary used")
        try assertEqual(parsed?.windows[0].durationMinutes, 300, "primary minutes")
        try assertEqual(parsed?.windows[1].usedPercent, 62.0, "secondary used")
        try assertEqual(parsed?.credit?.balanceText, "$25.00", "credit balance")
    }

    static func testCodexCLIStatus() throws {
        let output = """
        Plan: Pro
        Session context: 18% left
        5h limit: 80% left (resets in 2h 30m)
        5h limit: 75% left (resets in 2h 15m)
        Weekly limit: 40% left (resets Oct 12)
        """
        let parsed = CodexParser.parseCLIStatusOutput(output)
        try assertTrue(parsed != nil, "parsed != nil")
        try assertEqual(parsed?.planName, "Pro", "planName")
        try assertEqual(parsed?.windows.count, 2, "deduplicated windows count")
        try assertEqual(parsed?.windows[0].usedPercent, 25, "latest 5h used")
        try assertEqual(parsed?.windows[0].resetDescription, "2h 15m", "5h reset")
        try assertEqual(parsed?.windows[1].usedPercent, 60, "weekly used")
    }

    static func testClaudeUsage() throws {
        let output = """
        Claude Max Subscription
        Current session
        ████████░░░░ 10% used
        Resets in 4h 00m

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
        try assertEqual(parsed?.windows[0].usedPercent, 68, "newest session frame wins")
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

    static func testClaudeDirectionAndResetBoundary() throws {
        let screen = """
        Current session
        11% used · 89% left
        Current week (all models)
        80% used
        Resets Tuesday
        """
        let parsed = ClaudeParser.parseUsageOutput(screen)
        try assertEqual(parsed?.windows.count, 2, "2 windows")
        try assertEqual(parsed?.windows[0].usedPercent, 11, "11% used not flipped by trailing '89% left'")
        try assertEqual(parsed?.windows[0].resetDescription, nil, "session does not steal weekly reset")
        try assertEqual(parsed?.windows[1].resetDescription, "Tuesday", "weekly keeps Tuesday")
    }

    static func testTerminalScreenCursorPositioning() throws {
        let raw = "\u{1B}[?1049h\u{1B}[1;1HCurrent\u{1B}[9Gsession\r\u{1B}[1B\u{1B}[3G31%\u{1B}[7Gused"
        try assertEqual(ANSIStripper.strip(raw).contains("Current session"), false, "stripper loses spacing")
        let screen = TerminalScreen.renderVisible(raw)
        try assertEqual(screen, "Current session\n  31% used", "rendered screen")
        let parsed = ClaudeParser.parseUsageOutput(raw)
        try assertEqual(parsed?.windows.first?.usedPercent, 31, "parsed from raw PTY bytes")
    }

    static func testTerminalScreenRepaint() throws {
        try assertEqual(TerminalScreen.renderVisible("31% used\u{1B}[1G32"), "32% used", "in-place repaint")
        try assertEqual(TerminalScreen.renderVisible("old line\r\nsecond\u{1B}[1A\r\u{1B}[2Knew"), "new\nsecond", "cursor up + erase")
        try assertEqual(
            TerminalScreen.renderVisible("\u{1B}[?1049hdialog\u{1B}[?1049lClaude Code didn't start"),
            "Claude Code didn't start",
            "alternate screen exit"
        )
        try assertEqual(TerminalScreen.renderVisible("한글\u{1B}[6Gx"), "한글 x", "wide chars")
    }

    static func testTerminalScreenED3AndVisibleText() throws {
        var screen = TerminalScreen(rows: 3, cols: 40)
        screen.feed("Quick safety check: trust this folder\r\nline2\r\nline3\r\nline4\r\n")
        // Scrollback has the trust prompt, but visibleText should NOT contain scrolled-off trust dialog
        try assertTrue(!screen.visibleText.contains("Quick safety check"), "visibleText excludes scrollback")
        try assertTrue(screen.text.contains("Quick safety check"), "full text includes scrollback")
        // CSI 3 J clears scrollback while preserving visible screen
        screen.feed("\u{1B}[3J")
        try assertTrue(!screen.text.contains("Quick safety check"), "CSI 3 J cleared scrollback")
        try assertTrue(screen.visibleText.contains("line4"), "CSI 3 J kept live visible grid")
    }

    static func testTerminalScreenIncrementalAndWideOverwrite() throws {
        // Split CSI sequence across two `feed` calls must match a single feed
        var inc = TerminalScreen(rows: 10, cols: 40)
        inc.feed("A\u{1B}[2")
        inc.feed("CB")
        try assertEqual(inc.visibleText, "A  B", "split CSI sequence")

        // Overwriting leading half of a wide Hangul char must clear its filler half -> "X B"
        try assertEqual(TerminalScreen.renderVisible("가B\rX"), "X B", "wide char overwrite clears filler")
    }

    static func testTerminalScreenAlternateCursorIsolation() throws {
        let raw = "A\u{1B}[?1049h\u{1B}[3;4H\u{1B}7\u{1B}[?1049lB"
        try assertEqual(TerminalScreen.renderVisible(raw), "AB", "alternate screen restores main cursor cleanly")
    }

    static func testClaudeRealPTYCapture() throws {
        guard let data = Data(base64Encoded: claudeUsagePTYCapture) else {
            throw SelfTestFailure.assertionFailed("fixture base64 decode failed")
        }
        let raw = String(decoding: data, as: UTF8.self)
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

        // API key confirmation dialog also has ──── and ❯ 1. Yes — MUST NOT be treated as prompt ready!
        let apiKeyDialog = """
        ────────────────────────────────
        Detected a custom API key in your environment.
        Do you want to use this API key?
        ❯ 1. Yes
          2. No (recommended)
        ────────────────────────────────
        """
        try assertTrue(!ClaudeParser.isPromptReady(apiKeyDialog), "API key dialog rejected")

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
        Warning: minor config notice {ignored}
        {
          "loggedIn": true,
          "authMethod": "claude.ai",
          "apiProvider": "firstParty",
          "subscriptionType": "ultra"
        }
        """
        let status = ClaudeParser.parseAuthStatus(json)
        try assertEqual(status?.loggedIn, true, "loggedIn")
        try assertEqual(status?.apiProvider, "firstParty", "apiProvider")
        try assertEqual(ClaudeParser.planName(fromSubscriptionType: status?.subscriptionType), "Ultra", "ultra plan")
        try assertEqual(ClaudeParser.parseAuthStatus("{\"loggedIn\": false, \"authMethod\": \"none\"}")?.loggedIn, false, "logged out")
    }

    static func testClaudePerModelRows() throws {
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
        try assertTrue(ClaudeParser.parseUsageOutput("Top MCP servers\ngithub 12% of my usage") == nil, "attribution ignored")
    }

    static func testClaudeRealAccountScreen() throws {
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
        try assertTrue(ClaudeParser.looksLoggedOut("Error: Not logged in. Please run `claude auth login`."), "logged out")
        try assertTrue(!ClaudeParser.looksLoggedOut("Current session: 12% used"), "logged in")
    }

    static func testAntigravityUsage() throws {
        let jsonOutput = """
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":0.955,"reset_time":"2026-12-19T11:35:15Z"},{"id":"gemini-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":0.84,"reset_time":"2026-12-12T16:35:15Z"}]},{"name":"Future Frontier","buckets":[{"id":"5h","name":"Five Hour","window":"5h","remaining_fraction":1}]}]}}}
        """
        let parsed = AntigravityParser.parseUsageJSON(jsonOutput)
        try assertTrue(parsed != nil, "parsed != nil")
        try assertEqual(parsed?.windows.count, 3, "windows count")
        try assertTrue(abs((parsed?.windows[0].usedPercent ?? 0) - 16.0) < 0.01, "5h used ~16%")
        try assertEqual(L10n.localizedWindowLabel(parsed!.windows[0], .en), "Gemini · 5h", "en gemini 5h")
        try assertEqual(L10n.localizedWindowLabel(parsed!.windows[0], .ko), "Gemini · 5시간", "ko gemini 5h")
        // Future unknown group localizes cleanly without hardcoded Korean!
        try assertEqual(L10n.localizedWindowLabel(parsed!.windows[2], .en), "Future Frontier · 5h", "dynamic group EN")
        try assertEqual(L10n.localizedWindowLabel(parsed!.windows[2], .ja), "Future Frontier · 5時間", "dynamic group JA")
        try assertTrue(parsed!.windows[2].isUnusedFull, "unused flag set")
    }

    // MARK: - Models, Cache & Collector Checks

    static func testUsageWindowNumericClamping() throws {
        let nanWin = UsageWindow(id: "a", label: "a", usedPercent: .nan)
        let infWin = UsageWindow(id: "b", label: "b", usedPercent: .infinity)
        try assertEqual(nanWin.usedPercent, 0, "NaN clamped to 0")
        try assertEqual(infWin.usedPercent, 0, "Inf clamped to 0")

        // Oversized finite number in decoded cache clamps safely into 0...100
        let hugeJSON = Data(#"{"id":"x","label":"x","usedPercent":1e100}"#.utf8)
        let decoded = try JSONDecoder().decode(UsageWindow.self, from: hugeJSON)
        try assertEqual(decoded.usedPercent, 100, "huge JSON percent clamped to 100")
    }

    static func testCacheStoreRoundTripAndPermissions() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentBaroTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("status.json")
        let store = CacheStore(fileURL: fileURL)
        let snapshot = UsageStoreSnapshot(
            snapshots: [
                AgentUsageSnapshot(
                    agent: .codex,
                    state: .ready,
                    planName: "Plus",
                    windows: [UsageWindow(id: "codex-primary", label: "5h Session", usedPercent: 45, durationMinutes: 300)],
                    updatedAt: Date(timeIntervalSince1970: 1_797_000_000)
                )
            ],
            lastUpdatedAt: Date(timeIntervalSince1970: 1_797_000_000)
        )

        try store.save(snapshot)
        let loaded = store.load()
        try assertEqual(loaded, snapshot, "cache round-trip")

        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        try assertEqual(perms & 0o777, 0o600, "cache file permissions 0600")
    }

    static func testCacheStoreCorruptScalarsSafe() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentBaroCorrupt-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let fileURL = tempDir.appendingPathComponent("status.json")
        let corruptJSON = """
        {
          "lastUpdatedAt": "2026-12-24T00:00:00Z",
          "snapshots": [
            null,
            "bad-string",
            123,
            {
              "agent": "codex",
              "state": "ready",
              "windows": [{"id": "codex-primary", "label": "5h", "usedPercent": 42}],
              "updatedAt": "2026-12-24T00:00:00Z",
              "isStale": false
            }
          ]
        }
        """
        try corruptJSON.write(to: fileURL, atomically: true, encoding: .utf8)
        let store = CacheStore(fileURL: fileURL)
        let loaded = store.load()
        try assertEqual(loaded?.snapshots.count, 1, "recovered valid snapshot skipping null/string/int without ObjC crash")
        try assertEqual(loaded?.snapshots.first?.windows.first?.usedPercent, 42, "recovered percent")
    }

    static func testStaleCacheAndDuplicateKeys() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentBaroCollector-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = CacheStore(fileURL: tempDir.appendingPathComponent("status.json"))
        let now = Date()
        // Save duplicate Claude entries (previously crashed Dictionary(uniqueKeysWithValues:)!)
        let duplicated = UsageStoreSnapshot(
            snapshots: [
                AgentUsageSnapshot(agent: .claude, state: .ready, windows: [UsageWindow(id: "s", label: "5h", usedPercent: 10)], updatedAt: now.addingTimeInterval(-300)),
                AgentUsageSnapshot(agent: .claude, state: .ready, windows: [UsageWindow(id: "s", label: "5h", usedPercent: 30)], updatedAt: now.addingTimeInterval(-60))
            ],
            lastUpdatedAt: now.addingTimeInterval(-60)
        )
        try store.save(duplicated)

        struct FailingClaudeProvider: AgentProvider {
            let kind: AgentKind = .claude
            func fetchUsage() async -> AgentUsageSnapshot {
                AgentUsageSnapshot(agent: .claude, state: .error, diagnostic: .timeout)
            }
        }

        let collector = UsageCollector(providers: [FailingClaudeProvider()], cacheStore: store, maxStaleAge: 3600)
        let refreshed = await collector.refreshAll()
        try assertEqual(refreshed.snapshots.count, 1, "snapshot count")
        try assertEqual(refreshed.snapshots[0].state, .ready, "stale fallback state")
        try assertTrue(refreshed.snapshots[0].isStale, "isStale")
        try assertEqual(refreshed.snapshots[0].windows.first?.usedPercent, 30, "newest duplicate preserved")
        try assertEqual(refreshed.highestUsedPercent, nil, "stale snapshot excluded from menu bar active max")

        // Now verify expired TTL does NOT preserve week-old stale cache
        let ancient = UsageStoreSnapshot(
            snapshots: [
                AgentUsageSnapshot(agent: .claude, state: .ready, windows: [UsageWindow(id: "s", label: "5h", usedPercent: 99)], updatedAt: now.addingTimeInterval(-86_400 * 7))
            ],
            lastUpdatedAt: now.addingTimeInterval(-86_400 * 7)
        )
        try store.save(ancient)
        let afterTTL = await collector.refreshAll()
        try assertEqual(afterTTL.snapshots[0].state, .error, "expired stale cache surfaces error")
    }

    static func testFresherCachePreservedOverOfflineFallback() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentBaroFresh-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = CacheStore(fileURL: tempDir.appendingPathComponent("status.json"))
        let now = Date()
        let fresherAppServer = UsageStoreSnapshot(
            snapshots: [
                AgentUsageSnapshot(
                    agent: .codex,
                    state: .ready,
                    windows: [UsageWindow(id: "codex-primary", label: "5h Session", usedPercent: 85, durationMinutes: 300)],
                    sourceDescription: "codex app-server",
                    updatedAt: now.addingTimeInterval(-120)
                )
            ],
            lastUpdatedAt: now.addingTimeInterval(-120)
        )
        try store.save(fresherAppServer)

        struct OlderOfflineCodexProvider: AgentProvider {
            let kind: AgentKind = .codex
            let oldDate: Date
            func fetchUsage() async -> AgentUsageSnapshot {
                AgentUsageSnapshot(
                    agent: .codex,
                    state: .ready,
                    windows: [UsageWindow(id: "codex-primary", label: "5h Session", usedPercent: 20, durationMinutes: 300)],
                    diagnostic: .offlineLocalSession,
                    sourceDescription: "local-codex-sessions",
                    updatedAt: oldDate,
                    isStale: true
                )
            }
        }

        let collector = UsageCollector(
            providers: [OlderOfflineCodexProvider(oldDate: now.addingTimeInterval(-3600))],
            cacheStore: store
        )
        let result = await collector.refreshAll()
        try assertEqual(result.snapshots[0].windows.first?.usedPercent, 85, "fresher cached app-server data preserved")
        try assertTrue(result.snapshots[0].isStale, "marked stale")
    }

    static func testNonTransientErrorNotMasked() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentBaroNonTrans-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = CacheStore(fileURL: tempDir.appendingPathComponent("status.json"))
        try store.save(UsageStoreSnapshot(snapshots: [
            AgentUsageSnapshot(agent: .claude, state: .ready, windows: [UsageWindow(id: "s", label: "5h", usedPercent: 50)], updatedAt: Date())
        ]))

        struct TrustRequiredProvider: AgentProvider {
            let kind: AgentKind = .claude
            func fetchUsage() async -> AgentUsageSnapshot {
                AgentUsageSnapshot(agent: .claude, state: .error, diagnostic: .trustRequired(workspacePath: "~/ClaudeWorkspace"))
            }
        }

        let collector = UsageCollector(providers: [TrustRequiredProvider()], cacheStore: store)
        let result = await collector.refreshAll()
        try assertEqual(result.snapshots[0].state, .error, "trustRequired is not masked by stale cache")
    }

    static func testLocalization() throws {
        try assertEqual(L10n.badgeConnected(.en), "Connected", "en connected")
        try assertEqual(L10n.badgeConnected(.ko), "연결됨", "ko connected")
        try assertEqual(L10n.badgeConnected(.ja), "接続済み", "ja connected")
        try assertEqual(L10n.badgeConnected(.zh), "已连接", "zh connected")

        // Verify diagnostics localize dynamically across all 4 languages with zero Korean leak in EN/JA/ZH
        let diag = UsageDiagnostic.timeout
        try assertTrue(L10n.diagnosticMessage(diag, agent: .codex, .en).contains("timed out"), "en timeout")
        try assertTrue(L10n.diagnosticMessage(diag, agent: .codex, .ko).contains("초과"), "ko timeout")
        try assertTrue(L10n.diagnosticMessage(diag, agent: .codex, .ja).contains("タイムアウト"), "ja timeout")
        try assertTrue(L10n.diagnosticMessage(diag, agent: .codex, .zh).contains("超时"), "zh timeout")

        // Verify dynamic Codex duration (3h) is NOT hardcoded as 5h
        let threeHourWin = UsageWindow(id: "codex-primary", label: "3h", usedPercent: 20, durationMinutes: 180)
        try assertEqual(L10n.localizedWindowLabel(threeHourWin, .en), "3h Session", "en 3h dynamic")
        try assertEqual(L10n.localizedWindowLabel(threeHourWin, .ko), "3시간 세션", "ko 3h dynamic")
        // Verify .trustRequired uses POSIX-safe $HOME expansion inside double quotes (never "~/...")
        let trustCmd = L10n.trustCommand(workspacePath: "~/Library/Application Support/AgentBaro/ClaudeWorkspace", cli: "claude")
        try assertEqual(trustCmd, #"cd "$HOME/Library/Application Support/AgentBaro/ClaudeWorkspace" && claude"#, "trust command uses $HOME")
        try assertEqual(AgentKind.claude.loginCommand, "claude auth login", "claude official login command")
    }

    static func testAppMetadata() throws {
        try assertEqual(AppMetadata.appName, "AgentBaro", "appName")
        try assertEqual(AppMetadata.version, "1.0.2", "version")
        try assertEqual(AppMetadata.build, "3", "build")
        try assertEqual(AppMetadata.author, "Emcalab", "author")
        try assertEqual(AppMetadata.licenseName, "MIT License", "license")
        try assertTrue(AppMetadata.mitLicenseText.contains("Copyright (c) 2026 Emcalab"), "mit copyright")
    }

    static func testPrivacyRedaction() throws {
        let home = NSHomeDirectory()
        let sample = "Path: \(home)/Library/Application Support/AgentBaro user=test.person@example.com key=sk-ant-1234567890abcdef"
        let redacted = ParserHelpers.redactSensitiveText(sample)
        try assertTrue(!redacted.contains(home), "home path removed")
        try assertTrue(!redacted.contains("test.person@example.com"), "email redacted")
        try assertTrue(!redacted.contains("sk-ant-1234567890abcdef"), "api key redacted")
    }

    // MARK: - Black-Box Fake-CLI E2E QA Checks

    static func testE2EMissingBinary() throws {
        let runner = CommandRunner()
        let result = runner.run(executablePath: "/nonexistent/agentbaro-missing-bin", arguments: [], timeoutSeconds: 2)
        try assertEqual(result.exitCode, -1, "missing binary returns -1 cleanly")
        try assertEqual(result.timedOut, false, "not timed out")
    }

    static func testE2EOutputFloodBounded() throws {
        let runner = CommandRunner()
        // Emit continuous output flood; runner must cap capture at maxCaptureBytes and return promptly.
        let result = runner.run(
            executablePath: "/usr/bin/yes",
            arguments: ["AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"],
            timeoutSeconds: 3
        )
        try assertTrue(result.stdout.utf8.count <= CommandRunner.maxCaptureBytes, "output capped at maxCaptureBytes")
        try assertTrue(result.timedOut, "overflow triggers bounded termination")
    }

    static func testE2ESIGPIPESurvival() throws {
        let runner = CommandRunner()
        // Child exits immediately without reading stdin; parent must survive SIGPIPE.
        let result = runner.runJSONRPCStaged(
            executablePath: "/usr/bin/true",
            arguments: [],
            steps: [CommandRunner.JSONRPCStep(messages: [String(repeating: "x", count: 8192)], expectResponseID: 1)],
            timeoutSeconds: 2
        )
        try assertEqual(result.timedOut, false, "clean exit without crash")
    }

    static func testE2EGrandchildNoRace() throws {
        let runner = CommandRunner()
        let start = Date()
        // Immediate child prints "hello" and spawns a background sleeper inheriting stdout, then exits.
        let result = runner.run(
            executablePath: "/bin/sh",
            arguments: ["-c", "echo hello; (sleep 5 &) ; exit 0"],
            timeoutSeconds: 2
        )
        let elapsed = Date().timeIntervalSince(start)
        try assertTrue(elapsed < 2.0, "returned promptly after child exited without 5s grandchild hang")
        try assertTrue(result.stdout.contains("hello"), "captured parent stdout")
    }

    static func testE2ECodexFakeAppServer() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentBaroFakeCodex-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let fakeCodex = tempDir.appendingPathComponent("codex")
        let script = """
        #!/bin/sh
        echo "WARN plugin: unauthorized webhook" >&2
        init_seen=0
        while IFS= read -r line; do
            case "$line" in
                *'"method":"initialize"'*)
                    init_seen=1
                    printf '{"jsonrpc":"2.0","id":1,"result":{"capabilities":{}},"error":null}\\n'
                    ;;
                *'"method":"account/rateLimits/read"'*)
                    if [ "$init_seen" -ne 1 ]; then
                        printf '{"jsonrpc":"2.0","id":2,"error":{"code":-32002,"message":"not initialized"}}\\n'
                        exit 0
                    fi
                    printf '{"jsonrpc":"2.0","id":2,"method":"server/ping","params":{}}\\n'
                    printf '{"jsonrpc":"2.0","id":2,"result":{"rateLimits":{"primary":{"usedPercent":55,"windowDurationMins":300,"resetsAt":1893456000},"secondary":{"usedPercent":20,"windowDurationMins":10080,"resetsAt":1893900000},"planType":"plus"},"rateLimitResetCredits":{"availableCount":1,"credits":[{"status":"available","title":"Full reset","expiresAt":1893900000}]}}}\\n'
                    exit 0
                    ;;
            esac
        done
        """
        try writeExecutableScript(script, at: fakeCodex)

        let runner = CommandRunner()
        let rpcResult = runner.runJSONRPCStaged(
            executablePath: fakeCodex.path,
            arguments: ["app-server", "--listen", "stdio://"],
            steps: [
                CommandRunner.JSONRPCStep(messages: [#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#], expectResponseID: 1),
                CommandRunner.JSONRPCStep(messages: [#"{"jsonrpc":"2.0","method":"initialized","params":{}}"#, #"{"jsonrpc":"2.0","id":2,"method":"account/rateLimits/read","params":{}}"#], expectResponseID: 2)
            ],
            timeoutSeconds: 5
        )
        let parsed = CodexParser.parseAppServerRateLimits(rpcResult.stdout, expectedID: 2)
        try assertTrue(parsed != nil, "fake codex parsed (exit=\(rpcResult.exitCode) timedOut=\(rpcResult.timedOut) stdout=\(rpcResult.stdout) stderr=\(rpcResult.stderr))")
        try assertEqual(parsed?.windows.count, 2, "fake codex 2 windows")
        try assertEqual(parsed?.windows[0].usedPercent, 55, "fake codex 55%")
        try assertEqual(parsed?.credit?.label, "reset-coupon", "fake codex coupon")
    }

    static func testE2EAntigravityFakeCLI() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentBaroFakeAGY-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let fakeAgy = tempDir.appendingPathComponent("agy")
        let script = """
        #!/bin/sh
        echo "Warning: optional plugin authentication required" >&2
        echo '{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-5h","window":"5h","remaining_fraction":0.75,"reset_time":"2026-12-30T10:00:00Z"}]}]}}}'
        """
        try writeExecutableScript(script, at: fakeAgy)

        let runner = CommandRunner()
        let result = runner.run(executablePath: fakeAgy.path, arguments: ["usage", "--json"], timeoutSeconds: 5)
        let parsed = AntigravityParser.parseUsageJSON(result.stdout)
        try assertEqual(parsed?.windows.first?.usedPercent, 25, "stdout JSON parsed despite stderr warning")
    }

    static func testE2EClaudeFakeTrustPrompt() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentBaroFakeClaude-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let fakeClaude = tempDir.appendingPathComponent("claude")
        let script = """
        #!/bin/sh
        if [ "$1" = "auth" ] && [ "$2" = "status" ]; then
            echo '{"loggedIn": true, "authMethod": "claude.ai", "apiProvider": "firstParty", "subscriptionType": "max"}'
            exit 0
        fi
        printf 'Quick safety check: Is this a project you created or one you trust?\\n'
        printf '❯ No, exit\\n'
        printf '  Yes, I trust this folder\\n'
        sleep 2
        """
        try writeExecutableScript(script, at: fakeClaude)

        // Verify PTY sees trust prompt and does NOT send Enter/approve it
        let runner = CommandRunner()
        var sawTrust = false
        var sentAnything = false
        let pty = runner.runInteractivePTY(
            executablePath: fakeClaude.path,
            arguments: [],
            timeoutSeconds: 4
        ) { visibleScreen, _ in
            if ClaudeParser.isTrustPrompt(visibleScreen) {
                sawTrust = true
                return .finish
            }
            if ClaudeParser.isPromptReady(visibleScreen) {
                sentAnything = true
                return .send("/usage\r")
            }
            return .wait
        }
        try assertTrue(sawTrust, "trust prompt detected on visible viewport")
        try assertTrue(!sentAnything, "never auto-submitted anything to trust dialog")
        try assertTrue(pty.stdout.contains("Quick safety check"), "screen captured")
    }
}

extension UsageCoreCheckMain {
    /// Raw PTY bytes from Claude Code 2.1.346 `/usage` (40x120, mock account: 31% session, 11% weekly).
    static let claudeUsagePTYCapture = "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"
}
