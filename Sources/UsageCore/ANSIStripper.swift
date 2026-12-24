import Foundation

public enum ANSIStripper {
    // Compiled once at startup — safe for concurrent reads on NSRegularExpression.
    private static let stringSeqRegex = try! NSRegularExpression(
        pattern: "\\x1B[\\]PX^_][^\\x07\\x1B]*(?:\\x07|\\x1B\\\\|$)",
        options: []
    )
    private static let csiRegex = try! NSRegularExpression(
        pattern: "(?:\\x1B\\[|\u{009B})[0-?]*[ -/]*[@-~]",
        options: []
    )
    private static let charsetSeqRegex = try! NSRegularExpression(
        pattern: "\\x1B[()*+\\-./#% ][ -~]",
        options: []
    )
    private static let esc2ByteRegex = try! NSRegularExpression(
        pattern: "\\x1B[@-Z\\\\-_78=>]",
        options: []
    )

    /// Removes ANSI CSI/OSC/DCS/APC/charset escape sequences and normalizes carriage returns.
    public static func strip(_ input: String) -> String {
        var result = input
        for regex in [stringSeqRegex, csiRegex, charsetSeqRegex, esc2ByteRegex] {
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
        }

        result = result.replacingOccurrences(of: "\r\n", with: "\n")
        result = result.replacingOccurrences(of: "\r", with: "\n")
        return result
    }
}
