import Foundation

/// Minimal VT100/xterm screen emulator that turns raw PTY output into the text a person would see.
///
/// Full-screen TUIs such as Claude Code 2.x do not print spaces or newlines between words. They move
/// the cursor (`CSI n G`, `CSI n C`, `CSI n B`, `CSI r;c H`) and repaint only the cells that changed.
/// Deleting escape sequences therefore glues words together ("Currentsession", "31%used") and leaves
/// half-repainted fragments behind. Replaying the stream onto a grid recovers the real screen.
///
/// Supported: printable text (with wide/zero-width handling), CR/LF/BS/TAB, CUU/CUD/CUF/CUB/CNL/CPL,
/// CHA/HPA/VPA/CUP, ED/EL/ECH/DCH/ICH/IL/DL, SU/SD, DECSTBM, save/restore cursor, alternate screen
/// (`?47`, `?1047`, `?1049`). Everything else (colors, modes, queries, OSC/DCS strings) is ignored.
public struct TerminalScreen {
    public let rows: Int
    public let cols: Int

    private static let blank: Character = " "
    /// Marks the right half of a double-width character; dropped when rendering text.
    private static let filler: Character = "\u{0}"
    private static let maxScrollback = 2000
    private static let maxParameter = 100_000

    private var grid: [[Character]]
    private var inactiveGrid: [[Character]]
    private var usingAlternate = false
    private var scrollback: [[Character]] = []
    private var row = 0
    private var col = 0
    private var savedRow = 0
    private var savedCol = 0
    private var scrollTop = 0
    private var scrollBottom: Int
    private var pendingWrap = false

    public init(rows: Int = 50, cols: Int = 120) {
        let r = max(rows, 2)
        let c = max(cols, 2)
        self.rows = r
        self.cols = c
        self.scrollBottom = r - 1
        let empty = Array(repeating: Array(repeating: TerminalScreen.blank, count: c), count: r)
        self.grid = empty
        self.inactiveGrid = empty
    }

    /// Replays `raw` on a fresh screen and returns the visible text: main-screen scrollback and main
    /// screen, followed by the alternate screen while a full-screen app is still showing it.
    public static func render(_ raw: String, rows: Int = 50, cols: Int = 120) -> String {
        var screen = TerminalScreen(rows: rows, cols: cols)
        screen.feed(raw)
        return screen.text
    }

    /// Visible text with trailing spaces trimmed and leading/trailing blank lines removed.
    public var text: String {
        let mainGrid = usingAlternate ? inactiveGrid : grid
        var lines = scrollback.map(TerminalScreen.lineText) + mainGrid.map(TerminalScreen.lineText)
        if usingAlternate {
            lines += grid.map(TerminalScreen.lineText)
        }
        while let last = lines.last, last.isEmpty { lines.removeLast() }
        while let first = lines.first, first.isEmpty { lines.removeFirst() }
        return lines.joined(separator: "\n")
    }

    public mutating func feed(_ text: String) {
        let scalars = Array(text.unicodeScalars)
        let count = scalars.count
        var index = 0
        while index < count {
            let value = scalars[index].value
            if value == 0x1B {
                index = handleEscape(scalars, at: index)
                continue
            }
            switch value {
            case 0x0D:
                col = 0
                pendingWrap = false
            case 0x0A, 0x0B, 0x0C:
                lineFeed()
            case 0x08:
                if col > 0 { col -= 1 }
                pendingWrap = false
            case 0x09:
                col = min(cols - 1, (col / 8 + 1) * 8)
            case 0x00..<0x20, 0x7F, 0x80..<0xA0:
                break
            default:
                put(scalars[index])
            }
            index += 1
        }
    }

    // MARK: - Text output

    private static func lineText(_ line: [Character]) -> String {
        var text = String(line.filter { $0 != TerminalScreen.filler })
        while let last = text.last, last == " " { text.removeLast() }
        return text
    }

    private func blankLine() -> [Character] {
        Array(repeating: TerminalScreen.blank, count: cols)
    }

    private func blankGrid() -> [[Character]] {
        Array(repeating: blankLine(), count: rows)
    }

    private func clampRow(_ value: Int) -> Int { min(max(value, 0), rows - 1) }
    private func clampCol(_ value: Int) -> Int { min(max(value, 0), cols - 1) }

    // MARK: - Primitives

    private mutating func put(_ scalar: Unicode.Scalar) {
        let value = scalar.value
        if TerminalScreen.isZeroWidth(value) { return }
        let width = TerminalScreen.isWide(value) ? 2 : 1

        if pendingWrap {
            col = 0
            lineFeed()
        }
        if width == 2 && col == cols - 1 {
            grid[row][col] = TerminalScreen.blank
            col = 0
            lineFeed()
        }
        grid[row][col] = Character(scalar)
        if width == 2 {
            grid[row][col + 1] = TerminalScreen.filler
        }
        if col + width >= cols {
            col = cols - 1
            pendingWrap = true
        } else {
            col += width
        }
    }

    private mutating func lineFeed() {
        pendingWrap = false
        if row == scrollBottom {
            scrollUp(1)
        } else if row < rows - 1 {
            row += 1
        }
    }

    private mutating func scrollUp(_ amount: Int) {
        for _ in 0..<min(max(1, amount), rows) {
            let removed = grid.remove(at: scrollTop)
            if !usingAlternate && scrollTop == 0 {
                scrollback.append(removed)
                let overflow = scrollback.count - TerminalScreen.maxScrollback
                if overflow > 0 {
                    scrollback.removeFirst(overflow)
                }
            }
            grid.insert(blankLine(), at: scrollBottom)
        }
    }

    private mutating func scrollDown(_ amount: Int) {
        for _ in 0..<min(max(1, amount), rows) {
            grid.remove(at: scrollBottom)
            grid.insert(blankLine(), at: scrollTop)
        }
    }

    private mutating func eraseCells(row targetRow: Int, from start: Int, to end: Int) {
        let lower = max(0, start)
        let upper = min(cols, end)
        guard lower < upper else { return }
        for c in lower..<upper {
            grid[targetRow][c] = TerminalScreen.blank
        }
    }

    private mutating func setAlternate(_ on: Bool, saveCursor: Bool) {
        if on && !usingAlternate {
            if saveCursor {
                savedRow = row
                savedCol = col
            }
            inactiveGrid = grid
            grid = blankGrid()
            usingAlternate = true
        } else if !on && usingAlternate {
            grid = inactiveGrid
            inactiveGrid = blankGrid()
            usingAlternate = false
            if saveCursor {
                row = savedRow
                col = savedCol
            }
        }
        pendingWrap = false
    }

    // MARK: - Escape sequences

    /// Handles the escape sequence starting at `index` (which holds ESC) and returns the index after it.
    private mutating func handleEscape(_ s: [Unicode.Scalar], at index: Int) -> Int {
        let count = s.count
        guard index + 1 < count else { return count }

        switch s[index + 1] {
        case "[":
            var j = index + 2
            let paramStart = j
            while j < count, (0x30...0x3F).contains(s[j].value) { j += 1 }
            let paramEnd = j
            while j < count, (0x20...0x2F).contains(s[j].value) { j += 1 }
            let hasIntermediate = j > paramEnd
            guard j < count else { return count }  // incomplete sequence at end of buffer
            let command = s[j]
            guard (0x40...0x7E).contains(command.value) else { return j }  // malformed: drop it

            var params = ""
            params.unicodeScalars.append(contentsOf: s[paramStart..<paramEnd])
            var privateMarker: Character?
            if let first = params.first, "?<=>".contains(first) {
                privateMarker = first
                params.removeFirst()
            }
            handleCSI(params: params, privateMarker: privateMarker, hasIntermediate: hasIntermediate, command: command)
            return j + 1

        case "]", "P", "X", "^", "_":
            // OSC / DCS / SOS / PM / APC strings, terminated by BEL or ST (ESC \)
            var j = index + 2
            while j < count {
                if s[j].value == 0x07 { return j + 1 }
                if s[j].value == 0x1B, j + 1 < count, s[j + 1] == "\\" { return j + 2 }
                j += 1
            }
            return count

        case "7":
            savedRow = row
            savedCol = col
            return index + 2

        case "8":
            row = savedRow
            col = savedCol
            pendingWrap = false
            return index + 2

        case "M":
            if row == scrollTop {
                scrollDown(1)
            } else if row > 0 {
                row -= 1
            }
            return index + 2

        case "D":
            lineFeed()
            return index + 2

        case "E":
            col = 0
            lineFeed()
            return index + 2

        case "c":
            self = TerminalScreen(rows: rows, cols: cols)
            return index + 2

        case "(", ")", "*", "+", "-", ".", "/", "#", "%", " ":
            // Charset designation and similar three-byte sequences
            return min(count, index + 3)

        default:
            return index + 2
        }
    }

    private mutating func handleCSI(params: String, privateMarker: Character?, hasIntermediate: Bool, command: Unicode.Scalar) {
        if hasIntermediate { return }

        let values: [Int?] = params.isEmpty
            ? []
            : params.split(separator: ";", omittingEmptySubsequences: false).map { Int($0) }

        func arg(_ position: Int, _ fallback: Int) -> Int {
            guard position < values.count, let value = values[position], value > 0 else { return fallback }
            return min(value, TerminalScreen.maxParameter)
        }

        func mode(_ position: Int) -> Int {
            guard position < values.count, let value = values[position] else { return 0 }
            return value
        }

        if let marker = privateMarker {
            if marker == "?", command == "h" || command == "l" {
                let enable = command == "h"
                for case let value? in values {
                    if value == 1049 {
                        setAlternate(enable, saveCursor: true)
                    } else if value == 47 || value == 1047 {
                        setAlternate(enable, saveCursor: false)
                    }
                }
            }
            return
        }

        var handled = true
        switch command {
        case "A":
            row = max(0, row - arg(0, 1))
        case "B", "e":
            row = min(rows - 1, row + arg(0, 1))
        case "C", "a":
            col = min(cols - 1, col + arg(0, 1))
        case "D":
            col = max(0, col - arg(0, 1))
        case "E":
            row = min(rows - 1, row + arg(0, 1))
            col = 0
        case "F":
            row = max(0, row - arg(0, 1))
            col = 0
        case "G", "`":
            col = clampCol(arg(0, 1) - 1)
        case "d":
            row = clampRow(arg(0, 1) - 1)
        case "H", "f":
            row = clampRow(arg(0, 1) - 1)
            col = clampCol(arg(1, 1) - 1)
        case "J":
            switch mode(0) {
            case 0:
                eraseCells(row: row, from: col, to: cols)
                if row + 1 < rows {
                    for r in (row + 1)..<rows { grid[r] = blankLine() }
                }
            case 1:
                for r in 0..<row { grid[r] = blankLine() }
                eraseCells(row: row, from: 0, to: col + 1)
            default:
                grid = blankGrid()
            }
        case "K":
            switch mode(0) {
            case 0: eraseCells(row: row, from: col, to: cols)
            case 1: eraseCells(row: row, from: 0, to: col + 1)
            default: grid[row] = blankLine()
            }
        case "X":
            eraseCells(row: row, from: col, to: col + arg(0, 1))
        case "P":
            let amount = min(arg(0, 1), cols - col)
            var line = grid[row]
            line.removeSubrange(col..<(col + amount))
            line.append(contentsOf: Array(repeating: TerminalScreen.blank, count: amount))
            grid[row] = line
        case "@":
            let amount = min(arg(0, 1), cols - col)
            var line = grid[row]
            line.insert(contentsOf: Array(repeating: TerminalScreen.blank, count: amount), at: col)
            grid[row] = Array(line.prefix(cols))
        case "L":
            if row >= scrollTop && row <= scrollBottom {
                for _ in 0..<min(arg(0, 1), scrollBottom - row + 1) {
                    grid.remove(at: scrollBottom)
                    grid.insert(blankLine(), at: row)
                }
            }
        case "M":
            if row >= scrollTop && row <= scrollBottom {
                for _ in 0..<min(arg(0, 1), scrollBottom - row + 1) {
                    grid.remove(at: row)
                    grid.insert(blankLine(), at: scrollBottom)
                }
            }
        case "S":
            scrollUp(arg(0, 1))
        case "T":
            scrollDown(arg(0, 1))
        case "r":
            let top = arg(0, 1) - 1
            let bottom = arg(1, rows) - 1
            if top >= 0 && top < bottom && bottom < rows {
                scrollTop = top
                scrollBottom = bottom
            } else {
                scrollTop = 0
                scrollBottom = rows - 1
            }
            row = 0
            col = 0
        case "s":
            savedRow = row
            savedCol = col
        case "u":
            row = savedRow
            col = savedCol
        default:
            handled = false
        }
        if handled {
            pendingWrap = false
        }
    }

    // MARK: - Character width

    private static let zeroWidthRanges: [ClosedRange<UInt32>] = [
        0x0300...0x036F, 0x200B...0x200F, 0x2060...0x2060, 0xFE00...0xFE0F, 0xE0100...0xE01EF
    ]

    private static let wideRanges: [ClosedRange<UInt32>] = [
        0x1100...0x115F, 0x2E80...0x303E, 0x3041...0x33FF, 0x3400...0x4DBF, 0x4E00...0x9FFF,
        0xA000...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFF60,
        0xFFE0...0xFFE6, 0x1F300...0x1F64F, 0x1F900...0x1F9FF, 0x20000...0x3FFFD
    ]

    private static func isZeroWidth(_ value: UInt32) -> Bool {
        value >= 0x0300 && zeroWidthRanges.contains(where: { $0.contains(value) })
    }

    private static func isWide(_ value: UInt32) -> Bool {
        value >= 0x1100 && wideRanges.contains(where: { $0.contains(value) })
    }
}
