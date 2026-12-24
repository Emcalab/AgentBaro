import Foundation

public enum CodexParser {
    private static let dollarRegex = try! NSRegularExpression(pattern: "\\$\\s*\\d+(?:\\.\\d+)?")

    public struct ParsedCodexUsage: Sendable, Equatable {
        public let planName: String?
        public let windows: [UsageWindow]
        public let credit: CreditInfo?
    }

    public struct ParsedSessionUsage: Sendable, Equatable {
        public let usage: ParsedCodexUsage
        public let recordedAt: Date?
    }

    /// Parses live `codex app-server` JSON-RPC `account/rateLimits/read` response.
    public static func parseAppServerRateLimits(_ jsonText: String, expectedID: Int? = nil) -> ParsedCodexUsage? {
        let root = ParserHelpers.extractJSONObject(from: jsonText) { obj in
            if let m = obj["method"], !(m is NSNull) { return false }
            if let e = obj["error"], !(e is NSNull) { return false }
            if let expectedID {
                guard ParserHelpers.intValue(obj["id"]) == expectedID else { return false }
            }
            return obj["result"] is [String: Any]
        }
        guard let root, let result = root["result"] as? [String: Any] else {
            return nil
        }

        let rateLimits = (result["rateLimits"] as? [String: Any])
            ?? ((result["rateLimitsByLimitId"] as? [String: Any])?["codex"] as? [String: Any])

        var windows: [UsageWindow] = []
        var planName: String?
        var creditInfo: CreditInfo?

        if let rateLimits {
            if let primary = rateLimits["primary"] as? [String: Any],
               let used = ParserHelpers.doubleValue(primary["usedPercent"] ?? primary["used_percent"]) {
                let mins = clampedDurationMinutes(ParserHelpers.intValue(primary["windowDurationMins"] ?? primary["window_minutes"]), fallback: 300)
                let resetDate = ParserHelpers.dateFromUnix(primary["resetsAt"] ?? primary["resets_at"])
                windows.append(UsageWindow(
                    id: "codex-primary",
                    label: windowLabel(minutes: mins, fallback: "5h Session"),
                    usedPercent: used,
                    resetsAt: resetDate,
                    durationMinutes: mins
                ))
            }

            if let secondary = rateLimits["secondary"] as? [String: Any],
               let used = ParserHelpers.doubleValue(secondary["usedPercent"] ?? secondary["used_percent"]) {
                let mins = clampedDurationMinutes(ParserHelpers.intValue(secondary["windowDurationMins"] ?? secondary["window_minutes"]), fallback: 10080)
                let resetDate = ParserHelpers.dateFromUnix(secondary["resetsAt"] ?? secondary["resets_at"])
                windows.append(UsageWindow(
                    id: "codex-secondary",
                    label: windowLabel(minutes: mins, fallback: "7-Day Limit"),
                    usedPercent: used,
                    resetsAt: resetDate,
                    durationMinutes: mins
                ))
            }

            creditInfo = parseCreditsObject(rateLimits["credits"] as? [String: Any])

            let rawPlan = (rateLimits["planType"] as? String) ?? (rateLimits["plan_type"] as? String)
            planName = formatPlanName(rawPlan)
        }

        // Parse free reset coupons if available (e.g. "Full reset (Weekly + 5 hr)")
        if let resetCredits = result["rateLimitResetCredits"] as? [String: Any],
           let availableCount = ParserHelpers.intValue(resetCredits["availableCount"]),
           availableCount > 0, availableCount <= 10_000 {
            let coupons = (resetCredits["credits"] as? [[String: Any]]) ?? []
            let activeCoupon = coupons.first { (($0["status"] as? String)?.lowercased() ?? "available") == "available" } ?? coupons.first
            let title = (activeCoupon?["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let expiresDate = ParserHelpers.dateFromUnix(activeCoupon?["expiresAt"])

            var parts: [String] = ["\(availableCount)x"]
            if let title, !title.isEmpty {
                parts.append(title)
            }
            if let expiresDate {
                let fmt = DateFormatter()
                fmt.locale = Locale(identifier: "en_US_POSIX")
                fmt.dateFormat = "M/d"
                parts.append("(~\(fmt.string(from: expiresDate)))")
            }
            let couponSummary = parts.joined(separator: " ")

            if let existing = creditInfo {
                let prefix = existing.isUnlimited ? "Unlimited" : existing.balanceText
                creditInfo = CreditInfo(
                    label: "credits-and-coupon",
                    balanceText: "\(prefix) · \(couponSummary)",
                    isUnlimited: false
                )
            } else {
                creditInfo = CreditInfo(label: "reset-coupon", balanceText: couponSummary)
            }
        }

        guard !windows.isEmpty || creditInfo != nil else { return nil }
        return ParsedCodexUsage(planName: planName, windows: windows, credit: creditInfo)
    }

    /// Parses the latest `rate_limits` payload from Codex JSONL session files (`~/.codex/sessions/**/*.jsonl`).
    public static func parseSessionJSONL(_ content: String) -> ParsedCodexUsage? {
        parseSessionJSONLWithTimestamp(content)?.usage
    }

    /// Same as `parseSessionJSONL` but also extracts the event's own `timestamp` (so freshness does not rely on file mtime).
    public static func parseSessionJSONLWithTimestamp(_ content: String) -> ParsedSessionUsage? {
        let lines = content.split(whereSeparator: \.isNewline)
        var fallbackMatch: ParsedSessionUsage?

        for line in lines.reversed() {
            guard line.contains("rate_limits"),
                  let data = String(line).data(using: .utf8),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let payload = root["payload"] as? [String: Any],
                  let rateLimits = payload["rate_limits"] as? [String: Any] else {
                continue
            }

            let limitID = (rateLimits["limit_id"] as? String) ?? (rateLimits["limitId"] as? String)
            let isPrimaryCodex = (limitID == nil || limitID?.lowercased() == "codex")

            var windows: [UsageWindow] = []

            if let primary = rateLimits["primary"] as? [String: Any],
               let used = ParserHelpers.doubleValue(primary["used_percent"] ?? primary["usedPercent"]) {
                let mins = clampedDurationMinutes(ParserHelpers.intValue(primary["window_minutes"] ?? primary["windowDurationMins"]), fallback: 300)
                let resetDate = ParserHelpers.dateFromUnix(primary["resets_at"] ?? primary["resetsAt"])
                windows.append(UsageWindow(
                    id: "codex-primary",
                    label: windowLabel(minutes: mins, fallback: "5h Session"),
                    usedPercent: used,
                    resetsAt: resetDate,
                    durationMinutes: mins
                ))
            }

            if let secondary = rateLimits["secondary"] as? [String: Any],
               let used = ParserHelpers.doubleValue(secondary["used_percent"] ?? secondary["usedPercent"]) {
                let mins = clampedDurationMinutes(ParserHelpers.intValue(secondary["window_minutes"] ?? secondary["windowDurationMins"]), fallback: 10080)
                let resetDate = ParserHelpers.dateFromUnix(secondary["resets_at"] ?? secondary["resetsAt"])
                windows.append(UsageWindow(
                    id: "codex-secondary",
                    label: windowLabel(minutes: mins, fallback: "7-Day Limit"),
                    usedPercent: used,
                    resetsAt: resetDate,
                    durationMinutes: mins
                ))
            }

            let creditInfo = parseCreditsObject(rateLimits["credits"] as? [String: Any])
            let planName = formatPlanName((rateLimits["plan_type"] as? String) ?? (rateLimits["planType"] as? String))

            guard !windows.isEmpty || creditInfo != nil else { continue }

            let recordedAt: Date? = {
                if let tsStr = root["timestamp"] as? String {
                    return ParserHelpers.dateFromISO8601(tsStr)
                }
                return ParserHelpers.dateFromUnix(root["timestamp"])
            }()

            let match = ParsedSessionUsage(
                usage: ParsedCodexUsage(planName: planName, windows: windows, credit: creditInfo),
                recordedAt: recordedAt
            )
            if isPrimaryCodex {
                return match
            }
            if fallbackMatch == nil {
                fallbackMatch = match
            }
        }
        return fallbackMatch
    }

    /// Parses interactive `codex /status` terminal output as a fallback when `app-server` is unavailable.
    public static func parseCLIStatusOutput(_ rawOutput: String) -> ParsedCodexUsage? {
        let clean = rawOutput.contains("\u{1B}") ? TerminalScreen.renderVisible(rawOutput) : ANSIStripper.strip(rawOutput)
        let lines = clean.split(whereSeparator: \.isNewline).map(String.init)
        var windows: [UsageWindow] = []
        var planName: String?
        var credit: CreditInfo?

        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let lower = trimmed.lowercased()

            if lower.contains("plan:") || lower.contains("subscription:") {
                if let value = trimmed.split(separator: ":", maxSplits: 1).last {
                    planName = formatPlanName(String(value))
                }
            }

            // Exclude context-window lines like "Session context: 18% left"
            let isContextLine = lower.contains("context")

            if !isContextLine && (lower.contains("5h") || lower.contains("5-hour") || lower.contains("session")) {
                if let pctMatch = ParserHelpers.extractPercent(from: trimmed) {
                    let isLeft = pctMatch.isRemaining ?? (lower.contains("left") || lower.contains("remaining"))
                    let used = (isLeft ? (100 - pctMatch.value) : pctMatch.value).safePercent
                    let resetDesc = ParserHelpers.extractResetDescription(from: trimmed)
                        ?? nextLineReset(lines: lines, index: index)
                    let window = UsageWindow(
                        id: "codex-5h",
                        label: "5h Session",
                        usedPercent: used,
                        resetDescription: resetDesc,
                        durationMinutes: 300
                    )
                    if let idx = windows.firstIndex(where: { $0.id == "codex-5h" }) {
                        windows[idx] = window
                    } else {
                        windows.append(window)
                    }
                }
            } else if lower.contains("weekly") || lower.contains("7-day") || lower.contains("7d") {
                if let pctMatch = ParserHelpers.extractPercent(from: trimmed) {
                    let isLeft = pctMatch.isRemaining ?? (lower.contains("left") || lower.contains("remaining"))
                    let used = (isLeft ? (100 - pctMatch.value) : pctMatch.value).safePercent
                    let resetDesc = ParserHelpers.extractResetDescription(from: trimmed)
                        ?? nextLineReset(lines: lines, index: index)
                    let window = UsageWindow(
                        id: "codex-weekly",
                        label: "7-Day Limit",
                        usedPercent: used,
                        resetDescription: resetDesc,
                        durationMinutes: 10080
                    )
                    if let idx = windows.firstIndex(where: { $0.id == "codex-weekly" }) {
                        windows[idx] = window
                    } else {
                        windows.append(window)
                    }
                }
            }

            if lower.contains("credit") || lower.contains("coupon") || lower.contains("balance") {
                if let amount = extractCurrencyOrNumber(from: trimmed) {
                    credit = CreditInfo(label: "credits", balanceText: amount)
                }
            }
        }

        guard !windows.isEmpty || credit != nil else { return nil }
        return ParsedCodexUsage(planName: planName, windows: windows, credit: credit)
    }

    public static func looksLoggedOut(_ rawOutput: String) -> Bool {
        let lower = ANSIStripper.strip(rawOutput).lowercased()
        let signals = [
            "not logged in",
            "please log in",
            "authentication required",
            "login required",
            "unauthenticated",
            "invalid_api_key"
        ]
        return signals.contains { lower.contains($0) }
    }

    private static func parseCreditsObject(_ credits: [String: Any]?) -> CreditInfo? {
        guard let credits else { return nil }
        let hasCredits = (credits["hasCredits"] as? Bool) ?? (credits["has_credits"] as? Bool) ?? false
        let unlimited = (credits["unlimited"] as? Bool) ?? false

        if unlimited {
            return CreditInfo(label: "credits", balanceText: "Unlimited", isUnlimited: true)
        }

        let rawBalance = credits["balance"]
        var displayBalance: String?
        var numericBalance: Double?

        if let str = rawBalance as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                displayBalance = trimmed
                let stripped = trimmed.replacingOccurrences(of: "$", with: "")
                    .replacingOccurrences(of: ",", with: "")
                    .trimmingCharacters(in: .whitespaces)
                numericBalance = Double(stripped)
            }
        } else if let num = ParserHelpers.doubleValue(rawBalance) {
            numericBalance = num
            if num > 0 {
                displayBalance = String(format: "$%.2f", num)
            }
        }

        if hasCredits, let displayBalance {
            if let numericBalance, numericBalance <= 0 {
                return nil
            }
            return CreditInfo(label: "credits", balanceText: displayBalance)
        }
        return nil
    }

    private static func formatPlanName(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .split(separator: " ")
            .map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }
            .joined(separator: " ")
    }

    private static func clampedDurationMinutes(_ minutes: Int?, fallback: Int) -> Int {
        guard let minutes, (1...525_600).contains(minutes) else { return fallback }
        return minutes
    }

    private static func windowLabel(minutes: Int, fallback: String) -> String {
        if minutes >= 60 * 24 * 6 {
            let days = Int(round(Double(minutes) / (60.0 * 24.0)))
            return "\(days)-Day Limit"
        }
        if minutes >= 60 {
            let hours = Int(round(Double(minutes) / 60.0))
            return "\(hours)h Session"
        }
        return fallback
    }

    private static func nextLineReset(lines: [String], index: Int) -> String? {
        guard index + 1 < lines.count else { return nil }
        return ParserHelpers.extractResetDescription(from: lines[index + 1])
    }

    private static func extractCurrencyOrNumber(from line: String) -> String? {
        let range = NSRange(line.startIndex..., in: line)
        guard let match = dollarRegex.firstMatch(in: line, range: range),
              let r = Range(match.range, in: line) else {
            return nil
        }
        return String(line[r]).replacingOccurrences(of: " ", with: "")
    }
}
