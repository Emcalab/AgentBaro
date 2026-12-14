import Foundation

public enum ClaudeParser {
    public struct ParsedClaudeUsage: Sendable, Equatable {
        public let planName: String?
        public let windows: [UsageWindow]
        public let credit: CreditInfo?
    }

    /// Parses Claude Code `/usage` terminal output (session %, weekly %, extra/bonus usage, reset times).
    /// Accepts either an already rendered screen or raw PTY output (which is replayed via `TerminalScreen`).
    public static func parseUsageOutput(_ rawOutput: String) -> ParsedClaudeUsage? {
        let clean = rawOutput.contains("\u{1B}") ? TerminalScreen.render(rawOutput) : rawOutput
        let lines = clean.split(whereSeparator: \.isNewline).map {
            $0.trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }

        var windows: [UsageWindow] = []
        var planName: String?
        var credit: CreditInfo?

        var currentSection: Section?
        // Header-like line directly above a limit row whose header we don't recognise
        // (Claude Code renders some rows from server-provided labels, e.g. a new model).
        var headerAbove: (index: Int, text: String)?

        for (index, line) in lines.enumerated() {
            let lower = line.lowercased()
            // Whitespace-free key so headers still match if spacing was lost ("Currentsession").
            let key = lower.filter { !$0.isWhitespace }

            if planName == nil {
                if key.contains("claudemax") { planName = "Max" }
                else if key.contains("claudepro") { planName = "Pro" }
                else if key.contains("claudeteam") { planName = "Team" }
                else if key.contains("claudeenterprise") { planName = "Enterprise" }
            }

            // "Resets in 5h 3m" must not be mistaken for a section header.
            let isResetLine = key.hasPrefix("resets") || key.hasPrefix("renews")
            var isSectionHeader = false
            if !isResetLine, let header = sectionHeader(line: line, key: key) {
                currentSection = header
                headerAbove = nil
                isSectionHeader = true
            }

            if let pct = extractPercent(from: line) {
                let isLimitRow = key.contains("%used") || key.contains("%left") || key.contains("%remaining")
                var target: (id: String, label: String)?
                if case .window(let id, let label)? = currentSection {
                    target = (id: id, label: label)
                } else if isLimitRow, let above = headerAbove, above.index == index - 1 {
                    target = (id: "claude-row-\(slug(above.text))", label: above.text)
                }
                if let target {
                    let isRemaining = lower.contains("left") || lower.contains("remaining")
                    let used = isRemaining ? (100 - pct) : pct
                    if !windows.contains(where: { $0.id == target.id }) {
                        windows.append(UsageWindow(
                            id: target.id,
                            label: target.label,
                            usedPercent: used,
                            resetDescription: findNearbyResetDescription(lines: lines, from: index)
                        ))
                    }
                    currentSection = nil
                    headerAbove = nil
                    continue
                }
            }

            if case .credit(let label)? = currentSection, !key.contains("cost") {
                if let amount = extractCurrencySummary(from: line) {
                    credit = CreditInfo(label: label, balanceText: amount)
                }
            }

            if !isResetLine && !isSectionHeader && isHeaderLike(line) {
                headerAbove = (index: index, text: line)
            }
        }

        // Also try JSON payload format (e.g. Claude statusLine JSON or API rate_limits JSON)
        if windows.isEmpty, let jsonParsed = parseJSONRateLimits(clean) {
            return jsonParsed
        }

        guard !windows.isEmpty || credit != nil else { return nil }
        return ParsedClaudeUsage(planName: planName, windows: windows, credit: credit)
    }

    public static func looksLoggedOut(_ rawOutput: String) -> Bool {
        let lower = ANSIStripper.strip(rawOutput).lowercased()
        let signals = [
            "not logged in",
            "please run `claude login`",
            "claude login",
            "sign in to claude",
            "login required",
            "invalid api key",
            "authentication required",
            "select login method"
        ]
        return signals.contains { lower.contains($0) }
    }

    // MARK: - Interactive session helpers (operate on a rendered screen)

    /// Claude Code's folder-trust dialog ("Quick safety check ... Yes, I trust this folder").
    public static func isTrustPrompt(_ screen: String) -> Bool {
        let lower = screen.lowercased()
        return lower.contains("trust this folder")
            || lower.contains("do you trust the files in this folder")
            || lower.contains("quick safety check")
    }

    /// True when the highlighted (❯) option of the trust dialog is the "Yes" option.
    /// Claude Code 2.1+ highlights "No, exit" by default; older versions highlighted "1. Yes, proceed".
    public static func trustSelectionIsYes(_ screen: String) -> Bool {
        guard let selected = screen.split(separator: "\n").first(where: { $0.contains("❯") }) else {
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

    /// The REPL input box is on screen (a `❯` prompt line next to a `────` border) and no dialog is open.
    public static func isPromptReady(_ screen: String) -> Bool {
        if isTrustPrompt(screen) || screen.lowercased().contains("select login method") {
            return false
        }
        let lines = screen.split(separator: "\n")
        let hasBorder = lines.contains(where: { $0.contains("────") })
        let hasPrompt = lines.contains(where: { line in
            line.drop(while: { $0 == " " }).hasPrefix("❯")
        })
        return hasBorder && hasPrompt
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
        guard let start = output.firstIndex(of: "{"),
              let end = output.lastIndex(of: "}"),
              start < end,
              let data = String(output[start...end]).data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return AuthStatus(
            loggedIn: root["loggedIn"] as? Bool,
            authMethod: root["authMethod"] as? String,
            apiProvider: root["apiProvider"] as? String,
            subscriptionType: root["subscriptionType"] as? String
        )
    }

    /// Maps `subscriptionType` ("max", "pro", "team", "enterprise", ...) to a display name.
    public static func planName(fromSubscriptionType type: String?) -> String? {
        guard let lower = type?.lowercased(), !lower.isEmpty else { return nil }
        if lower.contains("max") { return "Max" }
        if lower.contains("pro") { return "Pro" }
        if lower.contains("team") { return "Team" }
        if lower.contains("enterprise") { return "Enterprise" }
        return lower.prefix(1).uppercased() + String(lower.dropFirst())
    }

    private static func cleanResetText(_ text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespaces)
        // Drop progress suffixes such as " · 33m of 5h" / " · day 6 of 7"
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
        guard let start = text.firstIndex(of: "{"),
              let end = text.lastIndex(of: "}"),
              start < end,
              let data = String(text[start...end]).data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let rateLimits = (root["rate_limits"] as? [String: Any]) ?? root
        var windows: [UsageWindow] = []

        if let fiveHour = rateLimits["five_hour"] as? [String: Any],
           let used = (fiveHour["used_percentage"] as? Double) ?? (fiveHour["utilization"] as? Double) {
            windows.append(UsageWindow(
                id: "claude-session",
                label: "현재 세션 (5h)",
                usedPercent: used,
                resetsAt: parseISOOrUnix(fiveHour["resets_at"])
            ))
        }

        if let sevenDay = rateLimits["seven_day"] as? [String: Any],
           let used = (sevenDay["used_percentage"] as? Double) ?? (sevenDay["utilization"] as? Double) {
            windows.append(UsageWindow(
                id: "claude-weekly",
                label: "주간 한도",
                usedPercent: used,
                resetsAt: parseISOOrUnix(sevenDay["resets_at"])
            ))
        }

        guard !windows.isEmpty else { return nil }
        return ParsedClaudeUsage(planName: nil, windows: windows, credit: nil)
    }

    private static func extractPercent(from line: String) -> Double? {
        guard let regex = try? NSRegularExpression(pattern: "(\\d+(?:\\.\\d+)?)\\s*%"),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range(at: 1), in: line) else {
            return nil
        }
        return Double(line[range])
    }

    private static func findNearbyResetDescription(lines: [String], from index: Int) -> String? {
        let upper = min(lines.count - 1, index + 2)
        for i in index...upper {
            let line = lines[i]
            if let regex = try? NSRegularExpression(pattern: "(?:resets?|renews?)\\s*(?:in|at|on)?\\s*:?\\s*([^\\n]+)", options: [.caseInsensitive]),
               let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
               let range = Range(match.range(at: 1), in: line) {
                let text = cleanResetText(String(line[range]))
                if !text.isEmpty {
                    return text
                }
            }
        }
        return nil
    }

    private static func extractCurrencySummary(from line: String) -> String? {
        let money = "(?:[A-Z]{0,3}\\$|€|£|₩|¥)\\s*\\d[\\d,]*(?:\\.\\d+)?"
        if let range = line.range(of: "\(money)\\s*(?:/|of)\\s*\(money)", options: .regularExpression) {
            return String(line[range])
        }
        if let range = line.range(of: money, options: .regularExpression) {
            return String(line[range]).replacingOccurrences(of: " ", with: "")
        }
        return nil
    }

    // MARK: - Section detection

    private enum Section {
        case window(id: String, label: String)
        case credit(label: String)
    }

    private static func sectionHeader(line: String, key: String) -> Section? {
        let qualifier = modelQualifier(in: line)
        let mentionsFiveHour = key.range(of: "(^|[^0-9])5h", options: .regularExpression) != nil
        if key.contains("currentsession") || key.contains("5-hour") || mentionsFiveHour {
            if let qualifier {
                return .window(id: "claude-model-session-\(slug(qualifier))", label: qualifier)
            }
            return .window(id: "claude-session", label: "현재 세션 (5h)")
        }
        if key.contains("currentweek") || key.contains("allmodels") || key.contains("weekly") || key.contains("7-day") {
            if key.contains("sonnet") { return .window(id: "claude-weekly-sonnet", label: "주간 (Sonnet)") }
            if key.contains("opus") { return .window(id: "claude-weekly-opus", label: "주간 (Opus)") }
            if let qualifier {
                return .window(id: "claude-model-weekly-\(slug(qualifier))", label: qualifier)
            }
            return .window(id: "claude-weekly", label: "주간 한도")
        }
        if key.contains("extrausage") || key.contains("bonus") || key.contains("credit") || key.contains("coupon") {
            let isExtra = key.contains("extrausage") || key.contains("bonus")
            return .credit(label: isExtra ? "추가/보너스 크레딧" : line)
        }
        return nil
    }

    /// Model name in a limit header such as "Current week (Fable only)" → "Fable".
    /// Nil for generic qualifiers like "(all models)" or "(5h)".
    private static func modelQualifier(in line: String) -> String? {
        guard let open = line.firstIndex(of: "("),
              let close = line[open...].firstIndex(of: ")") else {
            return nil
        }
        var text = String(line[line.index(after: open)..<close]).trimmingCharacters(in: .whitespaces)
        if text.lowercased().hasSuffix(" only") {
            text = String(text.dropLast(5)).trimmingCharacters(in: .whitespaces)
        }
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

    private static func slug(_ text: String) -> String {
        var result = ""
        var lastWasDash = false
        for scalar in text.lowercased().unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                result.unicodeScalars.append(scalar)
                lastWasDash = false
            } else if !lastWasDash && !result.isEmpty {
                result.append("-")
                lastWasDash = true
            }
        }
        while result.hasSuffix("-") { result.removeLast() }
        return result.isEmpty ? "row" : result
    }

    private static func parseISOOrUnix(_ value: Any?) -> Date? {
        if let num = value as? Double, num > 1_000_000_000 {
            return Date(timeIntervalSince1970: num)
        }
        if let num = value as? Int, num > 1_000_000_000 {
            return Date(timeIntervalSince1970: TimeInterval(num))
        }
        if let str = value as? String {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = formatter.date(from: str) { return d }
            formatter.formatOptions = [.withInternetDateTime]
            return formatter.date(from: str)
        }
        return nil
    }
}
