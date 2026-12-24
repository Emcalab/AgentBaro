import Foundation

public enum ClaudeParser {
    private static let resetLineRegex = try! NSRegularExpression(
        pattern: "\\b(?:resets?|renews?)\\b\\s*(?:in|at|on)?\\s*:?\\s*([^\\n]+)",
        options: [.caseInsensitive]
    )
    private static let numberedOptionRegex = try! NSRegularExpression(pattern: "❯\\s*\\d+\\.")
    private static let fiveHourWordRegex = try! NSRegularExpression(pattern: "(?:^|\\b)5\\s*(?:h|hr|hours?)\\b", options: [.caseInsensitive])
    private static let currencyPairRegex: NSRegularExpression = {
        let money = "(?:[A-Z]{0,3}\\$|€|£|₩|¥)\\s*\\d[\\d,]*(?:\\.\\d+)?"
        return try! NSRegularExpression(pattern: "\(money)\\s*(?:/|of)\\s*\(money)")
    }()
    private static let currencySingleRegex = try! NSRegularExpression(
        pattern: "(?:[A-Z]{0,3}\\$|€|£|₩|¥)\\s*\\d[\\d,]*(?:\\.\\d+)?"
    )

    public struct ParsedClaudeUsage: Sendable, Equatable {
        public let planName: String?
        public let windows: [UsageWindow]
        public let credit: CreditInfo?
    }

    /// Parses Claude Code `/usage` terminal output (session %, weekly %, extra/bonus usage, reset times).
    /// Accepts either an already rendered screen or raw PTY output (which is replayed via `TerminalScreen`).
    public static func parseUsageOutput(_ rawOutput: String) -> ParsedClaudeUsage? {
        let clean = rawOutput.contains("\u{1B}") ? TerminalScreen.renderVisible(rawOutput) : rawOutput
        if let parsed = parseRenderedScreen(clean) {
            return parsed
        }
        // Fallback: if visible grid had nothing (e.g. non-fullscreen output scrolled above viewport), try full text.
        if rawOutput.contains("\u{1B}") {
            let full = TerminalScreen.render(rawOutput)
            if full != clean, let parsed = parseRenderedScreen(full) {
                return parsed
            }
        }
        // Also try JSON payload format (e.g. Claude statusLine JSON or API rate_limits JSON)
        return parseJSONRateLimits(rawOutput.contains("\u{1B}") ? ANSIStripper.strip(rawOutput) : rawOutput)
    }

    private static func parseRenderedScreen(_ clean: String) -> ParsedClaudeUsage? {
        let lines = clean.split(whereSeparator: \.isNewline).map {
            $0.trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }

        var windows: [UsageWindow] = []
        var planName: String?
        var credit: CreditInfo?

        var currentSection: Section?
        var headerAbove: (index: Int, text: String)?

        for (index, line) in lines.enumerated() {
            let lower = line.lowercased()
            let key = lower.filter { !$0.isWhitespace }

            if planName == nil {
                if lower.contains("claude ultra") || key.contains("claudeultra") { planName = "Ultra" }
                else if lower.contains("claude max") || key.contains("claudemax") { planName = "Max" }
                else if lower.contains("claude pro") && !lower.contains("claude promo") { planName = "Pro" }
                else if lower.contains("claude team") || key.contains("claudeteam") { planName = "Team" }
                else if lower.contains("claude enterprise") || key.contains("claudeenterprise") { planName = "Enterprise" }
            }

            let isResetLine = key.hasPrefix("resets") || key.hasPrefix("renews")
            let pctMatch = ParserHelpers.extractPercent(from: line)
            var isSectionHeader = false

            // Only match a section header on a percent line when no section is currently active,
            // so suffixes like "6% used · 33m of 5h" never steal a weekly row.
            if !isResetLine && (pctMatch == nil || currentSection == nil),
               let header = sectionHeader(line: line, lower: lower, key: key) {
                currentSection = header
                headerAbove = nil
                isSectionHeader = true
            }

            if let pctMatch {
                let isLimitRow = key.contains("%used") || key.contains("%left") || key.contains("%remaining")
                    || pctMatch.isRemaining != nil
                let isAttributionRow = lower.contains("of my usage") || lower.contains("of your usage")

                var target: (id: String, label: String)?
                if case .window(let id, let label)? = currentSection, !isAttributionRow {
                    target = (id: id, label: label)
                } else if isLimitRow, !isAttributionRow, let above = headerAbove, above.index == index - 1 {
                    target = (id: "claude-row-\(ParserHelpers.slug(above.text))", label: above.text)
                }

                if let target {
                    let isRemaining = pctMatch.isRemaining ?? (lower.contains("left") || lower.contains("remaining"))
                    let used = (isRemaining ? (100 - pctMatch.value) : pctMatch.value).safePercent
                    let window = UsageWindow(
                        id: target.id,
                        label: target.label,
                        usedPercent: used,
                        resetDescription: findNearbyResetDescription(lines: lines, from: index)
                    )
                    // Newest value wins if an earlier frame was scrolled up
                    if let existingIdx = windows.firstIndex(where: { $0.id == target.id }) {
                        windows[existingIdx] = window
                    } else {
                        windows.append(window)
                    }
                    currentSection = nil
                    headerAbove = nil
                    continue
                }
            }

            if case .credit(let label)? = currentSection, !key.contains("cost") {
                if let amount = extractCurrencySummary(from: line) {
                    credit = CreditInfo(label: label, balanceText: amount)
                    currentSection = nil
                    headerAbove = nil
                    continue
                }
            }

            if !isResetLine && !isSectionHeader && isHeaderLike(line) {
                // Unrecognized standalone section header clears stale previous section context
                if let current = currentSection {
                    if case .credit = current, !line.contains("$") {
                        currentSection = nil
                    } else if case .window = current, let above = headerAbove, index - above.index >= 2 {
                        currentSection = nil
                    }
                }
                headerAbove = (index: index, text: line)
            }
        }

        guard !windows.isEmpty || credit != nil else { return nil }
        return ParsedClaudeUsage(planName: planName, windows: windows, credit: credit)
    }

    public static func looksLoggedOut(_ rawOutput: String) -> Bool {
        let lower = ANSIStripper.strip(rawOutput).lowercased()
        let signals = [
            "not logged in",
            "please run `claude login`",
            "please run `claude auth login`",
            "sign in to claude",
            "login required",
            "invalid api key",
            "select login method"
        ]
        return signals.contains { lower.contains($0) }
    }

    // MARK: - Interactive session helpers (operate on a rendered visible screen)

    /// Claude Code's folder-trust dialog ("Quick safety check ... Yes, I trust this folder").
    public static func isTrustPrompt(_ screen: String) -> Bool {
        let lower = screen.lowercased()
        return lower.contains("trust this folder")
            || lower.contains("do you trust the files in this folder")
            || lower.contains("quick safety check")
    }

    /// True when the highlighted (❯) option of the trust dialog is the "Yes" option.
    public static func trustSelectionIsYes(_ screen: String) -> Bool {
        guard let selected = screen.split(separator: "\n").last(where: { $0.contains("❯") }) else {
            return false
        }
        return selected.lowercased().contains("yes")
    }

    /// Claude Code printed this after the trust dialog was declined and exited.
    public static func isUntrustedExit(_ screen: String) -> Bool {
        let lower = screen.lowercased()
        return lower.contains("didn't start because this folder isn't trusted")
            || lower.contains("didn’t start because this folder isn’t trusted")
    }

    /// The REPL input box is on screen: a bare `❯` prompt line framed directly above and below
    /// by `────` borders, and NOT a numbered selection menu or confirmation dialog.
    public static func isPromptReady(_ screen: String) -> Bool {
        let lower = screen.lowercased()
        if isTrustPrompt(screen)
            || lower.contains("select login method")
            || lower.contains("do you want to use this api key")
            || lower.contains("detected a custom api key")
            || lower.contains("enter to confirm")
            || lower.contains("choose the text style") {
            return false
        }

        let lines = screen.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let promptIndex = lines.lastIndex(where: {
            $0.drop(while: { $0 == " " }).hasPrefix("❯")
        }) else {
            return false
        }

        let promptLine = lines[promptIndex]
        let promptNSRange = NSRange(promptLine.startIndex..., in: promptLine)
        if numberedOptionRegex.firstMatch(in: promptLine, range: promptNSRange) != nil {
            return false
        }

        // Require horizontal border directly above (within 1 line) and directly below (within 1 line)
        let hasBorderAbove = (max(0, promptIndex - 2)..<promptIndex).contains { lines[$0].contains("────") }
        let hasBorderBelow = ((promptIndex + 1)..<min(lines.count, promptIndex + 3)).contains { lines[$0].contains("────") }
        return hasBorderAbove && hasBorderBelow
    }

    /// The `/usage` panel is still fetching ("Loading usage data…" / "Refreshing usage…"); more rows may follow.
    public static func isUsageLoading(_ screen: String) -> Bool {
        let lower = screen.lowercased()
        return lower.contains("refreshing usage") || lower.contains("loading usage")
    }

    /// `/usage` has no plan limits for this sign-in (e.g. API key / usage-billed org accounts).
    public static func showsNoUsageLimits(_ screen: String) -> Bool {
        screen.lowercased().contains("no usage limits to show")
    }

    /// Error text shown by the `/usage` page instead of limits, if any.
    public static func usageLoadError(_ screen: String) -> String? {
        let lower = screen.lowercased().replacingOccurrences(of: "’", with: "'")
        let signals = ["couldn't load usage data", "failed to load usage data", "usage page is rate limited"]
        return signals.first(where: { lower.contains($0) })
    }

    // MARK: - `claude auth status`

    public struct AuthStatus: Sendable, Equatable {
        public let loggedIn: Bool?
        public let authMethod: String?
        public let apiProvider: String?
        public let subscriptionType: String?
    }

    /// Parses the JSON printed by `claude auth status`.
    public static func parseAuthStatus(_ output: String) -> AuthStatus? {
        guard let root = ParserHelpers.extractJSONObject(from: output, matching: { obj in
            obj["loggedIn"] != nil || obj["authMethod"] != nil
        }) else {
            return nil
        }
        return AuthStatus(
            loggedIn: root["loggedIn"] as? Bool,
            authMethod: root["authMethod"] as? String,
            apiProvider: root["apiProvider"] as? String,
            subscriptionType: root["subscriptionType"] as? String
        )
    }

    /// Maps `subscriptionType` ("ultra", "max", "pro", "team", "enterprise", ...) to a display name.
    public static func planName(fromSubscriptionType type: String?) -> String? {
        guard let lower = type?.lowercased(), !lower.isEmpty else { return nil }
        if lower.contains("ultra") { return "Ultra" }
        if lower.contains("max") { return "Max" }
        if lower.contains("pro") { return "Pro" }
        if lower.contains("team") { return "Team" }
        if lower.contains("enterprise") { return "Enterprise" }
        return lower.prefix(1).uppercased() + String(lower.dropFirst())
    }

    private static func cleanResetText(_ text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespaces)
        if let separator = result.range(of: " · ") {
            result = String(result[..<separator.lowerBound])
        }
        while let last = result.last, last == "." || last == "," {
            result.removeLast()
        }
        if result.hasSuffix(")") && !result.contains("(") {
            result.removeLast()
        }
        if result.hasPrefix("(") && !result.contains(")") {
            result.removeFirst()
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    private static func parseJSONRateLimits(_ text: String) -> ParsedClaudeUsage? {
        guard let root = ParserHelpers.extractJSONObject(from: text, matching: { obj in
            obj["rate_limits"] != nil || obj["five_hour"] != nil || obj["seven_day"] != nil
        }) else {
            return nil
        }

        let rateLimits = (root["rate_limits"] as? [String: Any]) ?? root
        var windows: [UsageWindow] = []

        if let fiveHour = rateLimits["five_hour"] as? [String: Any],
           let used = ParserHelpers.doubleValue(fiveHour["used_percentage"] ?? fiveHour["utilization"]) {
            windows.append(UsageWindow(
                id: "claude-session",
                label: "Current Session (5h)",
                usedPercent: used,
                resetsAt: parseISOOrUnix(fiveHour["resets_at"]),
                durationMinutes: 300
            ))
        }

        if let sevenDay = rateLimits["seven_day"] as? [String: Any],
           let used = ParserHelpers.doubleValue(sevenDay["used_percentage"] ?? sevenDay["utilization"]) {
            windows.append(UsageWindow(
                id: "claude-weekly",
                label: "Weekly Limit",
                usedPercent: used,
                resetsAt: parseISOOrUnix(sevenDay["resets_at"]),
                durationMinutes: 10080
            ))
        }

        guard !windows.isEmpty else { return nil }
        return ParsedClaudeUsage(planName: nil, windows: windows, credit: nil)
    }

    private static func findNearbyResetDescription(lines: [String], from index: Int) -> String? {
        let upper = min(lines.count - 1, index + 2)
        for i in index...upper {
            let line = lines[i]
            // Stop before stealing a reset line that belongs to the next section or percentage row
            if i > index {
                let lower = line.lowercased()
                let key = lower.filter { !$0.isWhitespace }
                if ParserHelpers.extractPercent(from: line) != nil { break }
                if !key.hasPrefix("resets") && !key.hasPrefix("renews")
                    && sectionHeader(line: line, lower: lower, key: key) != nil {
                    break
                }
            }

            let range = NSRange(line.startIndex..., in: line)
            if let match = resetLineRegex.firstMatch(in: line, range: range),
               let r = Range(match.range(at: 1), in: line) {
                let text = cleanResetText(String(line[r]))
                if !text.isEmpty {
                    return text
                }
            }
        }
        return nil
    }

    private static func extractCurrencySummary(from line: String) -> String? {
        let range = NSRange(line.startIndex..., in: line)
        if let match = currencyPairRegex.firstMatch(in: line, range: range),
           let r = Range(match.range, in: line) {
            return String(line[r])
        }
        if let match = currencySingleRegex.firstMatch(in: line, range: range),
           let r = Range(match.range, in: line) {
            return String(line[r]).replacingOccurrences(of: " ", with: "")
        }
        return nil
    }

    // MARK: - Section detection

    private enum Section {
        case window(id: String, label: String)
        case credit(label: String)
    }

    private static func sectionHeader(line: String, lower: String, key: String) -> Section? {
        let headerPrefix = line.split(whereSeparator: { $0 == ":" || $0 == "%" }).first.map(String.init) ?? line
        let qualifier = modelQualifier(in: headerPrefix)
        let lowerRange = NSRange(lower.startIndex..., in: lower)
        let mentionsFiveHour = fiveHourWordRegex.firstMatch(in: lower, range: lowerRange) != nil

        if key.contains("currentsession") || key.contains("5-hour") || mentionsFiveHour {
            if let qualifier {
                return .window(id: "claude-model-session-\(ParserHelpers.slug(qualifier))", label: qualifier)
            }
            return .window(id: "claude-session", label: "Current Session (5h)")
        }
        if key.contains("currentweek") || key.contains("allmodels") || key.contains("weekly") || key.contains("7-day") {
            if key.contains("sonnet") { return .window(id: "claude-weekly-sonnet", label: "Weekly (Sonnet)") }
            if key.contains("opus") { return .window(id: "claude-weekly-opus", label: "Weekly (Opus)") }
            if let qualifier {
                return .window(id: "claude-model-weekly-\(ParserHelpers.slug(qualifier))", label: qualifier)
            }
            return .window(id: "claude-weekly", label: "Weekly Limit")
        }
        if key.contains("extrausage") || key.contains("bonus") || key.contains("credit") || key.contains("coupon") {
            let isExtra = key.contains("extrausage") || key.contains("bonus")
            return .credit(label: isExtra ? "extra-credits" : "credits")
        }
        return nil
    }

    /// Model name in a limit header such as "Current week (Fable only)" → "Fable".
    private static func modelQualifier(in line: String) -> String? {
        guard let open = line.firstIndex(of: "("),
              let close = line[open...].firstIndex(of: ")") else {
            return nil
        }
        var text = String(line[line.index(after: open)..<close]).trimmingCharacters(in: .whitespaces)
        if text.lowercased().hasSuffix(" only") {
            text = String(text.dropLast(5)).trimmingCharacters(in: .whitespaces)
        }
        // Reject timezone strings such as "Asia/Seoul"
        if text.contains("/") { return nil }
        let key = text.lowercased().filter { !$0.isWhitespace }
        let generic: Set<String> = ["", "allmodels", "5h", "5-hour", "5hours", "7-day", "7d", "weekly", "utc"]
        if generic.contains(key) || key.allSatisfy({ $0.isNumber }) {
            return nil
        }
        return text
    }

    private static func isHeaderLike(_ line: String) -> Bool {
        line.count <= 60
            && !line.contains("%")
            && !line.contains("$")
            && line.contains(where: { $0.isLetter })
    }

    private static func parseISOOrUnix(_ value: Any?) -> Date? {
        if let date = ParserHelpers.dateFromUnix(value) {
            return date
        }
        if let str = value as? String {
            return ParserHelpers.dateFromISO8601(str)
        }
        return nil
    }
}
