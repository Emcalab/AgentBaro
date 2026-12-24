import CoreFoundation
import Foundation

public enum ParserHelpers {
    private static let percentDirectionRegex = try! NSRegularExpression(
        pattern: "(\\d+(?:\\.\\d+)?)\\s*%\\s*(used|left|remaining)?",
        options: [.caseInsensitive]
    )
    private static let resetRegex = try! NSRegularExpression(
        pattern: "\\b(?:resets?|renews?)\\b\\s*(?:in|at|on)?\\s*:?\\s*([^)\\n]+)",
        options: [.caseInsensitive]
    )
    private static let emailRegex = try! NSRegularExpression(
        pattern: "[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}",
        options: [.caseInsensitive]
    )
    private static let secretTokenRegex = try! NSRegularExpression(
        pattern: "(?:sk-[A-Za-z0-9_-]{12,}|Bearer\\s+[A-Za-z0-9._-]{12,})",
        options: [.caseInsensitive]
    )

    /// Parses a finite `Double` from JSON numbers or strings, explicitly rejecting JSON booleans (`CFBoolean`).
    public static func doubleValue(_ any: Any?) -> Double? {
        let candidate: Double?
        switch any {
        case let n as NSNumber:
            guard CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
            candidate = n.doubleValue
        case let s as String:
            candidate = Double(s.trimmingCharacters(in: .whitespacesAndNewlines))
        default:
            candidate = nil
        }
        guard let d = candidate, d.isFinite else { return nil }
        return d
    }

    /// Safely converts a JSON integer/double into `Int` without trapping on overflow (`1e100`) or booleans.
    public static func intValue(_ any: Any?) -> Int? {
        guard let d = doubleValue(any) else { return nil }
        return Int(exactly: d.rounded())
    }

    /// Parses a Unix timestamp (seconds or milliseconds) into a bounded `Date` (2001..3000).
    public static func dateFromUnix(_ any: Any?) -> Date? {
        guard var seconds = doubleValue(any) else { return nil }
        if seconds > 100_000_000_000 {
            seconds /= 1000.0
        }
        guard seconds.isFinite, (1_000_000_000...32_503_680_000).contains(seconds) else {
            return nil
        }
        return Date(timeIntervalSince1970: seconds)
    }

    /// Parses ISO-8601 timestamps (with or without fractional seconds).
    public static func dateFromISO8601(_ str: String) -> Date? {
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFrac.date(from: trimmed) { return d }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: trimmed)
    }

    /// Extracts a JSON object dictionary robustly: full text -> line-by-line newest first -> balanced braces.
    public static func extractJSONObject(from text: String, matching: ([String: Any]) -> Bool = { _ in true }) -> [String: Any]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{"), trimmed.hasSuffix("}"),
           let data = trimmed.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           matching(obj) {
            return obj
        }

        // Line-by-line newest first (handles NDJSON and log lines containing `{}`)
        for rawLine in trimmed.split(whereSeparator: \.isNewline).reversed() {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix("{"), line.hasSuffix("}"),
                  let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  matching(obj) else {
                continue
            }
            return obj
        }

        // Balanced-brace scan (handles multi-line pretty JSON surrounded by warning text)
        var candidates: [String] = []
        var depth = 0
        var inString = false
        var escaped = false
        var startIdx: String.Index?

        for idx in trimmed.indices {
            let ch = trimmed[idx]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
                continue
            }
            if ch == "\"" {
                inString = true
            } else if ch == "{" {
                if depth == 0 { startIdx = idx }
                depth += 1
            } else if ch == "}" {
                if depth > 0 {
                    depth -= 1
                    if depth == 0, let s = startIdx {
                        candidates.append(String(trimmed[s...idx]))
                        startIdx = nil
                    }
                }
            }
        }

        for candidate in candidates.reversed() {
            guard let data = candidate.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  matching(obj) else {
                continue
            }
            return obj
        }
        return nil
    }

    public struct PercentMatch {
        public let value: Double
        /// Explicitly captured direction adjacent to the percentage (`used`, `left`/`remaining`), or `nil`.
        public let isRemaining: Bool?
    }

    /// Extracts the first finite percentage and its immediately adjacent qualifier (`used` vs `left`/`remaining`).
    public static func extractPercent(from line: String) -> PercentMatch? {
        let range = NSRange(line.startIndex..., in: line)
        guard let match = percentDirectionRegex.firstMatch(in: line, range: range),
              let numRange = Range(match.range(at: 1), in: line),
              let value = Double(line[numRange]),
              value.isFinite else {
            return nil
        }
        var isRemaining: Bool? = nil
        if match.range(at: 2).location != NSNotFound,
           let dirRange = Range(match.range(at: 2), in: line) {
            let dir = line[dirRange].lowercased()
            if dir == "left" || dir == "remaining" {
                isRemaining = true
            } else if dir == "used" {
                isRemaining = false
            }
        }
        return PercentMatch(value: value.safePercent, isRemaining: isRemaining)
    }

    public static func extractResetDescription(from line: String) -> String? {
        let range = NSRange(line.startIndex..., in: line)
        guard let match = resetRegex.firstMatch(in: line, range: range),
              let textRange = Range(match.range(at: 1), in: line) else {
            return nil
        }
        let cleaned = line[textRange].trimmingCharacters(in: CharacterSet(charactersIn: " ()[].,"))
        return cleaned.isEmpty ? nil : cleaned
    }

    public static func slug(_ text: String) -> String {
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

    /// Replaces the local home directory with `~` so macOS usernames never leak into UI or logs.
    public static func abbreviateHomePath(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return (path as NSString).abbreviatingWithTildeInPath
    }

    /// Redacts home paths, email addresses, and API/Bearer tokens from diagnostic strings.
    public static func redactSensitiveText(_ text: String) -> String {
        var result = text.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        let emailRange = NSRange(result.startIndex..., in: result)
        result = emailRegex.stringByReplacingMatches(in: result, range: emailRange, withTemplate: "<email>")
        let tokenRange = NSRange(result.startIndex..., in: result)
        result = secretTokenRegex.stringByReplacingMatches(in: result, range: tokenRange, withTemplate: "<redacted>")
        return result
    }
}
