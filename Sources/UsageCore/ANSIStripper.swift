import Foundation

public enum ANSIStripper {
    /// Removes ANSI CSI/OSC escape sequences and normalizes carriage returns from terminal output.
    public static func strip(_ input: String) -> String {
        var result = input

        // Remove OSC sequences: ESC ] ... (BEL or ESC \)
        if let oscRegex = try? NSRegularExpression(pattern: "\\x1B\\][^\\x07\\x1B]*(?:\\x07|\\x1B\\\\)", options: []) {
            let range = NSRange(result.startIndex..., in: result)
            result = oscRegex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
        }

        // Remove CSI sequences: ESC [ ... final byte
        if let csiRegex = try? NSRegularExpression(pattern: "\\x1B\\[[0-?]*[ -/]*[@-~]", options: []) {
            let range = NSRange(result.startIndex..., in: result)
            result = csiRegex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
        }

        // Remove remaining 2-byte ESC sequences
        if let escRegex = try? NSRegularExpression(pattern: "\\x1B[@-Z\\\\-_]", options: []) {
            let range = NSRange(result.startIndex..., in: result)
            result = escRegex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
        }

        // Normalize CRLF / CR
        result = result.replacingOccurrences(of: "\r\n", with: "\n")
        result = result.replacingOccurrences(of: "\r", with: "\n")

        return result
    }
}
