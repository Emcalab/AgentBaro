import Foundation

public enum AntigravityParser {
    private static let dollarRegex = try! NSRegularExpression(pattern: "\\$\\s*\\d+(?:\\.\\d+)?")
    private static let creditsRegex = try! NSRegularExpression(pattern: "(\\d[\\d,]*)\\s*credits?", options: [.caseInsensitive])

    public struct ParsedAntigravityUsage: Sendable, Equatable {
        public let planName: String?
        public let windows: [UsageWindow]
        public let credit: CreditInfo?
    }

    /// Parses official `agy usage --json` output into structured usage windows and reset dates.
    public static func parseUsageJSON(_ rawOutput: String) -> ParsedAntigravityUsage? {
        let clean = ANSIStripper.strip(rawOutput).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let root = ParserHelpers.extractJSONObject(from: clean, matching: { obj in
            (obj["command"] as? [String: Any])?["data"] != nil
        }),
              let command = root["command"] as? [String: Any],
              let commandData = command["data"] as? [String: Any],
              let groups = commandData["groups"] as? [[String: Any]] else {
            return nil
        }

        var windows: [UsageWindow] = []
        var seenIDs = Set<String>()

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
                guard let remainingFraction = ParserHelpers.doubleValue(bucket["remaining_fraction"]) else { continue }
                let usedPercent = ((1.0 - remainingFraction) * 100.0).safePercent
                let rawBucketID = (bucket["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let windowType = ((bucket["window"] as? String) ?? "").lowercased()

                let baseID: String
                if let rawBucketID, !rawBucketID.isEmpty {
                    let candidate = "agy-\(rawBucketID)"
                    baseID = seenIDs.contains(candidate)
                        ? "agy-\(ParserHelpers.slug(shortGroup))-\(rawBucketID)"
                        : candidate
                } else {
                    baseID = "agy-\(ParserHelpers.slug(shortGroup))-\(windowType.isEmpty ? "quota" : windowType)"
                }

                let finalID = seenIDs.contains(baseID) ? "\(baseID)-\(windows.count)" : baseID
                seenIDs.insert(finalID)

                let windowSuffix: String
                let durationMinutes: Int?
                switch windowType {
                case "5h":
                    windowSuffix = "5h"
                    durationMinutes = 300
                case "weekly":
                    windowSuffix = "Weekly"
                    durationMinutes = 10080
                default:
                    windowSuffix = (bucket["name"] as? String) ?? windowType
                    durationMinutes = nil
                }

                var resetDate: Date?
                if let resetStr = bucket["reset_time"] as? String, !resetStr.isEmpty {
                    resetDate = ParserHelpers.dateFromISO8601(resetStr)
                }

                let isUnused = (resetDate == nil && usedPercent == 0)

                windows.append(UsageWindow(
                    id: finalID,
                    label: "\(shortGroup) · \(windowSuffix)",
                    usedPercent: usedPercent,
                    resetsAt: resetDate,
                    resetDescription: isUnused ? "Unused (100% left)" : nil,
                    durationMinutes: durationMinutes,
                    windowGroup: shortGroup,
                    windowType: windowType.isEmpty ? nil : windowType,
                    isUnusedFull: isUnused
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

        let clean = rawOutput.contains("\u{1B}") ? TerminalScreen.renderVisible(rawOutput) : rawOutput
        let lines = clean.split(whereSeparator: \.isNewline).map {
            $0.trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }

        var windows: [UsageWindow] = []
        var planName: String?
        var credit: CreditInfo?

        for (index, line) in lines.enumerated() {
            let lower = line.lowercased()

            if planName == nil {
                if lower.contains("ai ultra") || lower.contains("ultra plan") { planName = "AI Ultra" }
                else if lower.contains("ai pro") || lower.contains("pro plan") { planName = "AI Pro" }
                else if lower.contains("ai plus") || lower.contains("plus plan") { planName = "Plus" }
                else if lower.contains("free") && (lower.contains("tier") || lower.contains("plan")) { planName = "Free" }
            }

            if (lower.contains("credit") || lower.contains("coupon") || lower.contains("bonus")) && credit == nil {
                if let balance = extractCreditValue(from: line) {
                    credit = CreditInfo(label: "ai-credits", balanceText: balance)
                }
            }

            if let pctMatch = ParserHelpers.extractPercent(from: line) {
                let isRemaining = pctMatch.isRemaining ?? (lower.contains("left") || lower.contains("remaining"))
                let used = (isRemaining ? (100 - pctMatch.value) : pctMatch.value).safePercent
                let resetDesc = ParserHelpers.extractResetDescription(from: line)
                    ?? (index + 1 < lines.count ? ParserHelpers.extractResetDescription(from: lines[index + 1]) : nil)

                let (id, label, wType, mins): (String, String, String, Int?)
                if lower.contains("5h") || lower.contains("5-hour") || lower.contains("five hour") || lower.contains("rolling") || lower.contains("session") {
                    (id, label, wType, mins) = ("agy-session", "5h Session", "5h", 300)
                } else if lower.contains("weekly") || lower.contains("7-day") || lower.contains("7d") || lower.contains("week") {
                    (id, label, wType, mins) = ("agy-weekly", "Weekly Limit", "weekly", 10080)
                } else if lower.contains("quota") || lower.contains("usage") || lower.contains("limit") || lower.contains("left") || lower.contains("used") {
                    (id, label, wType, mins) = ("agy-quota", "Quota", "quota", nil)
                } else {
                    continue
                }

                let window = UsageWindow(
                    id: id,
                    label: label,
                    usedPercent: used,
                    resetDescription: resetDesc,
                    durationMinutes: mins,
                    windowGroup: nil,
                    windowType: wType
                )
                if let existingIdx = windows.firstIndex(where: { $0.id == id }) {
                    windows[existingIdx] = window
                } else {
                    windows.append(window)
                }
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

    private static func extractCreditValue(from line: String) -> String? {
        let range = NSRange(line.startIndex..., in: line)
        if let match = dollarRegex.firstMatch(in: line, range: range),
           let r = Range(match.range, in: line) {
            return String(line[r]).replacingOccurrences(of: " ", with: "")
        }
        if let match = creditsRegex.firstMatch(in: line, range: range),
           let r = Range(match.range, in: line) {
            return String(line[r])
        }
        return nil
    }
}
