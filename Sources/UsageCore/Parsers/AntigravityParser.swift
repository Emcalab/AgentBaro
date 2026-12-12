import Foundation

public enum AntigravityParser {
    public struct ParsedAntigravityUsage: Sendable, Equatable {
        public let planName: String?
        public let windows: [UsageWindow]
        public let credit: CreditInfo?
    }

    /// Parses official `agy usage --json` output into structured usage windows and reset dates.
    public static func parseUsageJSON(_ rawOutput: String) -> ParsedAntigravityUsage? {
        let clean = ANSIStripper.strip(rawOutput).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = clean.firstIndex(of: "{"),
              let end = clean.lastIndex(of: "}"),
              start < end,
              let data = String(clean[start...end]).data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let command = root["command"] as? [String: Any],
              let commandData = command["data"] as? [String: Any],
              let groups = commandData["groups"] as? [[String: Any]] else {
            return nil
        }

        let isoWithFractional = ISO8601DateFormatter()
        isoWithFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoStandard = ISO8601DateFormatter()
        isoStandard.formatOptions = [.withInternetDateTime]

        var windows: [UsageWindow] = []

        for group in groups {
            let groupName = (group["name"] as? String) ?? "Models"
            let shortGroup = shortGroupLabel(groupName)
            guard let buckets = group["buckets"] as? [[String: Any]] else { continue }

            // Sort 5h before weekly within each group for quick scanning
            let sortedBuckets = buckets.sorted { lhs, rhs in
                let lw = (lhs["window"] as? String) ?? ""
                let rw = (rhs["window"] as? String) ?? ""
                if lw == "5h" && rw != "5h" { return true }
                if lw != "5h" && rw == "5h" { return false }
                return lw < rw
            }

            for bucket in sortedBuckets {
                guard let remainingFraction = doubleValue(bucket["remaining_fraction"]) else { continue }
                let usedPercent = max(0, min(100, (1.0 - remainingFraction) * 100.0))
                let bucketID = (bucket["id"] as? String) ?? "\(shortGroup)-\(windows.count)"
                let windowType = (bucket["window"] as? String) ?? ""

                let windowSuffix: String
                switch windowType {
                case "5h": windowSuffix = "5시간"
                case "weekly": windowSuffix = "주간"
                default: windowSuffix = (bucket["name"] as? String) ?? windowType
                }

                var resetDate: Date?
                if let resetStr = bucket["reset_time"] as? String, !resetStr.isEmpty {
                    resetDate = isoWithFractional.date(from: resetStr) ?? isoStandard.date(from: resetStr)
                }

                let resetDesc: String? = (resetDate == nil && usedPercent == 0) ? "미사용 (100% 남음)" : nil

                windows.append(UsageWindow(
                    id: "agy-\(bucketID)",
                    label: "\(shortGroup) · \(windowSuffix)",
                    usedPercent: usedPercent,
                    resetsAt: resetDate,
                    resetDescription: resetDesc
                ))
            }
        }

        guard !windows.isEmpty else { return nil }
        return ParsedAntigravityUsage(planName: nil, windows: windows, credit: nil)
    }

    /// Fallback parser for plain text `agy usage` or `/usage` output.
    public static func parseUsageOutput(_ rawOutput: String) -> ParsedAntigravityUsage? {
        if let jsonParsed = parseUsageJSON(rawOutput) {
            return jsonParsed
        }

        let clean = ANSIStripper.strip(rawOutput)
        let lines = clean.split(whereSeparator: \.isNewline).map {
            $0.trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }

        var windows: [UsageWindow] = []
        var planName: String?
        var credit: CreditInfo?

        for (index, line) in lines.enumerated() {
            let lower = line.lowercased()

            if planName == nil {
                if lower.contains("ai ultra") || lower.contains("ultra") { planName = "AI Ultra" }
                else if lower.contains("ai pro") || lower.contains("pro plan") { planName = "AI Pro" }
                else if lower.contains("plus") { planName = "Plus" }
                else if lower.contains("free") && (lower.contains("tier") || lower.contains("plan")) { planName = "Free" }
            }

            if (lower.contains("credit") || lower.contains("coupon") || lower.contains("bonus")) && credit == nil {
                if let balance = extractCreditValue(from: line) {
                    credit = CreditInfo(label: "AI 크레딧", balanceText: balance)
                }
            }

            if let pct = extractPercent(from: line) {
                let isRemaining = lower.contains("left") || lower.contains("remaining")
                let used = isRemaining ? (100 - pct) : pct
                let resetDesc = extractResetDescription(from: line)
                    ?? (index + 1 < lines.count ? extractResetDescription(from: lines[index + 1]) : nil)

                let (id, label): (String, String)
                if lower.contains("5h") || lower.contains("5-hour") || lower.contains("five hour") || lower.contains("rolling") || lower.contains("session") {
                    (id, label) = ("agy-session-\(windows.count)", "5시간 세션")
                } else if lower.contains("weekly") || lower.contains("7-day") || lower.contains("7d") || lower.contains("week") {
                    (id, label) = ("agy-weekly-\(windows.count)", "주간 한도")
                } else if lower.contains("quota") || lower.contains("usage") || lower.contains("limit") || lower.contains("left") || lower.contains("used") {
                    (id, label) = ("agy-quota-\(windows.count)", "할당량")
                } else {
                    continue
                }

                windows.append(UsageWindow(
                    id: id,
                    label: label,
                    usedPercent: used,
                    resetDescription: resetDesc
                ))
            }
        }

        guard !windows.isEmpty || credit != nil else { return nil }
        return ParsedAntigravityUsage(planName: planName, windows: windows, credit: credit)
    }

    public static func looksLoggedOut(_ rawOutput: String) -> Bool {
        let lower = ANSIStripper.strip(rawOutput).lowercased()
        let signals = [
            "please sign in",
            "not logged in",
            "sign in with google",
            "login with google",
            "select auth",
            "authentication required",
            "login required",
            "unauthenticated",
            "please log in"
        ]
        return signals.contains { lower.contains($0) }
    }

    private static func shortGroupLabel(_ rawName: String) -> String {
        let lower = rawName.lowercased()
        if lower.contains("gemini") { return "Gemini" }
        if lower.contains("claude") && lower.contains("gpt") { return "Claude/GPT" }
        return rawName
    }

    private static func doubleValue(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let s = any as? String { return Double(s) }
        return nil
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

    private static func extractCreditValue(from line: String) -> String? {
        if let regex = try? NSRegularExpression(pattern: "\\$\\s*\\d+(?:\\.\\d+)?"),
           let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
           let range = Range(match.range, in: line) {
            return String(line[range]).replacingOccurrences(of: " ", with: "")
        }
        if let regex = try? NSRegularExpression(pattern: "(\\d[\\d,]*)\\s*credits?", options: [.caseInsensitive]),
           let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
           let range = Range(match.range, in: line) {
            return String(line[range])
        }
        return nil
    }
}
