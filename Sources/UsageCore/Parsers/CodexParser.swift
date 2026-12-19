import Foundation

public enum CodexParser {
    public struct ParsedCodexUsage: Sendable, Equatable {
        public let planName: String?
        public let windows: [UsageWindow]
        public let credit: CreditInfo?
    }

    /// Parses live `codex app-server` JSON-RPC `account/rateLimits/read` response.
    public static func parseAppServerRateLimits(_ jsonText: String) -> ParsedCodexUsage? {
        let trimmed = jsonText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = trimmed.firstIndex(of: "{"),
              let end = trimmed.lastIndex(of: "}"),
              start < end,
              let data = String(trimmed[start...end]).data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = root["result"] as? [String: Any] else {
            return nil
        }

        let rateLimits = (result["rateLimits"] as? [String: Any])
            ?? ((result["rateLimitsByLimitId"] as? [String: Any])?["codex"] as? [String: Any])

        var windows: [UsageWindow] = []
        var planName: String?
        var creditInfo: CreditInfo?

        if let rateLimits {
            if let primary = rateLimits["primary"] as? [String: Any],
               let used = doubleValue(primary["usedPercent"] ?? primary["used_percent"]) {
                let mins = intValue(primary["windowDurationMins"] ?? primary["window_minutes"]) ?? 300
                let resetDate = dateFromUnix(primary["resetsAt"] ?? primary["resets_at"])
                windows.append(UsageWindow(
                    id: "codex-primary",
                    label: windowLabel(minutes: mins, fallback: "5h 세션"),
                    usedPercent: used,
                    resetsAt: resetDate
                ))
            }

            if let secondary = rateLimits["secondary"] as? [String: Any],
               let used = doubleValue(secondary["usedPercent"] ?? secondary["used_percent"]) {
                let mins = intValue(secondary["windowDurationMins"] ?? secondary["window_minutes"]) ?? 10080
                let resetDate = dateFromUnix(secondary["resetsAt"] ?? secondary["resets_at"])
                windows.append(UsageWindow(
                    id: "codex-secondary",
                    label: windowLabel(minutes: mins, fallback: "주간 한도"),
                    usedPercent: used,
                    resetsAt: resetDate
                ))
            }

            if let credits = rateLimits["credits"] as? [String: Any] {
                let hasCredits = (credits["hasCredits"] as? Bool) ?? (credits["has_credits"] as? Bool) ?? false
                let unlimited = (credits["unlimited"] as? Bool) ?? false
                let balance = (credits["balance"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

                if unlimited {
                    creditInfo = CreditInfo(label: "크레딧", balanceText: "무제한", isUnlimited: true)
                } else if hasCredits, let balance, !balance.isEmpty, balance != "0" {
                    creditInfo = CreditInfo(label: "크레딧 잔액", balanceText: balance)
                }
            }

            let rawPlan = (rateLimits["planType"] as? String) ?? (rateLimits["plan_type"] as? String)
            if let trimmedPlan = rawPlan?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmedPlan.isEmpty {
                planName = trimmedPlan.capitalized
            }
        }

        // Parse free reset coupons if available (e.g. "Full reset (Weekly + 5 hr)")
        if let resetCredits = result["rateLimitResetCredits"] as? [String: Any],
           let availableCount = intValue(resetCredits["availableCount"]),
           availableCount > 0 {
            let coupons = (resetCredits["credits"] as? [[String: Any]]) ?? []
            let activeCoupon = coupons.first { (($0["status"] as? String)?.lowercased() ?? "available") == "available" } ?? coupons.first
            let title = (activeCoupon?["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let expiresDate = dateFromUnix(activeCoupon?["expiresAt"])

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

            if let existing = creditInfo, !existing.isUnlimited {
                creditInfo = CreditInfo(
                    label: "reset-coupon",
                    balanceText: "\(existing.balanceText) · \(couponSummary)"
                )
            } else if creditInfo == nil {
                creditInfo = CreditInfo(label: "reset-coupon", balanceText: couponSummary)
            }
        }

        guard !windows.isEmpty || creditInfo != nil else { return nil }
        return ParsedCodexUsage(planName: planName, windows: windows, credit: creditInfo)
    }

    /// Parses the latest `rate_limits` payload from Codex JSONL session files (`~/.codex/sessions/**/*.jsonl`).
    public static func parseSessionJSONL(_ content: String) -> ParsedCodexUsage? {
        let lines = content.split(whereSeparator: \.isNewline)
        for line in lines.reversed() {
            guard line.contains("rate_limits"),
                  let data = String(line).data(using: .utf8),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let payload = root["payload"] as? [String: Any],
                  let rateLimits = payload["rate_limits"] as? [String: Any] else {
                continue
            }

            var windows: [UsageWindow] = []

            if let primary = rateLimits["primary"] as? [String: Any],
               let used = doubleValue(primary["used_percent"]) {
                let mins = intValue(primary["window_minutes"]) ?? 300
                let resetDate = dateFromUnix(primary["resets_at"])
                windows.append(UsageWindow(
                    id: "codex-primary",
                    label: windowLabel(minutes: mins, fallback: "5h 세션"),
                    usedPercent: used,
                    resetsAt: resetDate
                ))
            }

            if let secondary = rateLimits["secondary"] as? [String: Any],
               let used = doubleValue(secondary["used_percent"]) {
                let mins = intValue(secondary["window_minutes"]) ?? 10080
                let resetDate = dateFromUnix(secondary["resets_at"])
                windows.append(UsageWindow(
                    id: "codex-secondary",
                    label: windowLabel(minutes: mins, fallback: "주간 한도"),
                    usedPercent: used,
                    resetsAt: resetDate
                ))
            }

            var creditInfo: CreditInfo?
            if let credits = rateLimits["credits"] as? [String: Any] {
                let hasCredits = (credits["has_credits"] as? Bool) ?? false
                let unlimited = (credits["unlimited"] as? Bool) ?? false
                let balance = (credits["balance"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

                if unlimited {
                    creditInfo = CreditInfo(label: "크레딧", balanceText: "무제한", isUnlimited: true)
                } else if hasCredits, let balance, !balance.isEmpty, balance != "0" {
                    creditInfo = CreditInfo(label: "크레딧 잔액", balanceText: balance)
                }
            }

            let planType = (rateLimits["plan_type"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let formattedPlan = planType.flatMap { $0.isEmpty ? nil : $0.capitalized }

            if !windows.isEmpty || creditInfo != nil {
                return ParsedCodexUsage(planName: formattedPlan, windows: windows, credit: creditInfo)
            }
        }
        return nil
    }

    /// Parses interactive `codex /status` terminal output as a fallback when `app-server` is unavailable.
    public static func parseCLIStatusOutput(_ rawOutput: String) -> ParsedCodexUsage? {
        let clean = rawOutput.contains("\u{1B}") ? TerminalScreen.render(rawOutput) : ANSIStripper.strip(rawOutput)
        let lines = clean.split(whereSeparator: \.isNewline).map(String.init)
        var windows: [UsageWindow] = []
        var planName: String?
        var credit: CreditInfo?

        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let lower = trimmed.lowercased()

            if lower.contains("plan:") || lower.contains("subscription:") {
                if let value = trimmed.split(separator: ":", maxSplits: 1).last {
                    planName = value.trimmingCharacters(in: .whitespaces)
                }
            }

            if lower.contains("5h") || lower.contains("5-hour") || lower.contains("session") {
                if let pct = extractPercent(from: trimmed) {
                    let isLeft = lower.contains("left") || lower.contains("remaining")
                    let used = isLeft ? (100 - pct) : pct
                    let resetDesc = extractResetDescription(from: trimmed)
                        ?? nextLineReset(lines: lines, index: index)
                    windows.append(UsageWindow(
                        id: "codex-5h",
                        label: "5h 세션",
                        usedPercent: used,
                        resetDescription: resetDesc
                    ))
                }
            } else if lower.contains("weekly") || lower.contains("7-day") || lower.contains("7d") {
                if let pct = extractPercent(from: trimmed) {
                    let isLeft = lower.contains("left") || lower.contains("remaining")
                    let used = isLeft ? (100 - pct) : pct
                    let resetDesc = extractResetDescription(from: trimmed)
                        ?? nextLineReset(lines: lines, index: index)
                    windows.append(UsageWindow(
                        id: "codex-weekly",
                        label: "주간 한도",
                        usedPercent: used,
                        resetDescription: resetDesc
                    ))
                }
            }

            if lower.contains("credit") || lower.contains("coupon") || lower.contains("balance") {
                if let amount = extractCurrencyOrNumber(from: trimmed) {
                    credit = CreditInfo(label: "크레딧", balanceText: amount)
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
            "sign in to",
            "codex login",
            "authentication required",
            "unauthorized",
            "login required"
        ]
        return signals.contains { lower.contains($0) }
    }

    private static func windowLabel(minutes: Int, fallback: String) -> String {
        if minutes >= 60 * 24 * 6 {
            let days = Int(round(Double(minutes) / (60.0 * 24.0)))
            return "\(days)일 한도"
        }
        if minutes >= 60 {
            let hours = Int(round(Double(minutes) / 60.0))
            return "\(hours)시간 세션"
        }
        return fallback
    }

    private static func doubleValue(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let s = any as? String { return Double(s) }
        return nil
    }

    private static func intValue(_ any: Any?) -> Int? {
        if let i = any as? Int { return i }
        if let d = any as? Double { return Int(d) }
        return nil
    }

    private static func dateFromUnix(_ any: Any?) -> Date? {
        guard let seconds = doubleValue(any), seconds > 1_000_000_000 else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    private static func extractPercent(from line: String) -> Double? {
        guard let regex = try? NSRegularExpression(pattern: "(\\d+(?:\\.\\d+)?)\\s*%"),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range(at: 1), in: line) else {
            return nil
        }
        return Double(line[range])
    }

    private static func extractResetDescription(from line: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: "(?:resets?|renews?)\\s*(?:in|at|on)?\\s*:?\\s*([^)\\n]+)", options: [.caseInsensitive]),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range(at: 1), in: line) else {
            return nil
        }
        let cleaned = line[range].trimmingCharacters(in: CharacterSet(charactersIn: " ()[].,"))
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func nextLineReset(lines: [String], index: Int) -> String? {
        guard index + 1 < lines.count else { return nil }
        return extractResetDescription(from: lines[index + 1])
    }

    private static func extractCurrencyOrNumber(from line: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: "\\$\\s*\\d+(?:\\.\\d+)?"),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range, in: line) else {
            return nil
        }
        return String(line[range]).replacingOccurrences(of: " ", with: "")
    }
}
