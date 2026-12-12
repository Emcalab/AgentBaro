import Foundation

public enum ClaudeParser {
    public struct ParsedClaudeUsage: Sendable, Equatable {
        public let planName: String?
        public let windows: [UsageWindow]
        public let credit: CreditInfo?
    }

    /// Parses Claude Code `/usage` terminal output (session %, weekly %, extra/bonus usage, reset times).
    public static func parseUsageOutput(_ rawOutput: String) -> ParsedClaudeUsage? {
        let clean = ANSIStripper.strip(rawOutput)
        let lines = clean.split(whereSeparator: \.isNewline).map {
            $0.trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }

        var windows: [UsageWindow] = []
        var planName: String?
        var credit: CreditInfo?

        var currentSection: String?

        for (index, line) in lines.enumerated() {
            let lower = line.lowercased()

            if planName == nil {
                if lower.contains("claude max") { planName = "Max" }
                else if lower.contains("claude pro") { planName = "Pro" }
                else if lower.contains("claude team") { planName = "Team" }
                else if lower.contains("claude enterprise") { planName = "Enterprise" }
            }

            if lower.contains("current session") || lower.contains("5-hour") || lower.contains("5h") {
                currentSection = "session"
            } else if lower.contains("current week") || lower.contains("all models") || lower.contains("weekly") || lower.contains("7-day") {
                if lower.contains("sonnet") {
                    currentSection = "weekly-sonnet"
                } else if lower.contains("opus") {
                    currentSection = "weekly-opus"
                } else {
                    currentSection = "weekly"
                }
            } else if lower.contains("extra usage") || lower.contains("bonus") || lower.contains("credit") || lower.contains("coupon") {
                currentSection = "credit"
            }

            if currentSection == "credit" {
                if let amount = extractCurrencySummary(from: line) {
                    credit = CreditInfo(label: "추가/보너스 크레딧", balanceText: amount)
                }
                continue
            }

            if let pct = extractPercent(from: line), let section = currentSection {
                let isRemaining = lower.contains("left") || lower.contains("remaining")
                let used = isRemaining ? (100 - pct) : pct
                let resetDesc = findNearbyResetDescription(lines: lines, from: index)

                let (id, label): (String, String) = {
                    switch section {
                    case "session": return ("claude-session", "현재 세션 (5h)")
                    case "weekly-sonnet": return ("claude-weekly-sonnet", "주간 (Sonnet)")
                    case "weekly-opus": return ("claude-weekly-opus", "주간 (Opus)")
                    default: return ("claude-weekly", "주간 한도")
                    }
                }()

                if !windows.contains(where: { $0.id == id }) {
                    windows.append(UsageWindow(
                        id: id,
                        label: label,
                        usedPercent: used,
                        resetDescription: resetDesc
                    ))
                }
                currentSection = nil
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
                let text = line[range].trimmingCharacters(in: CharacterSet(charactersIn: " ()[].,"))
                if !text.isEmpty {
                    return text
                }
            }
        }
        return nil
    }

    private static func extractCurrencySummary(from line: String) -> String? {
        if let regex = try? NSRegularExpression(pattern: "\\$\\s*\\d+(?:\\.\\d+)?\\s*/\\s*\\$\\s*\\d+(?:\\.\\d+)?"),
           let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
           let range = Range(match.range, in: line) {
            return String(line[range])
        }
        if let regex = try? NSRegularExpression(pattern: "\\$\\s*\\d+(?:\\.\\d+)?"),
           let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
           let range = Range(match.range, in: line) {
            return String(line[range]).replacingOccurrences(of: " ", with: "")
        }
        return nil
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
