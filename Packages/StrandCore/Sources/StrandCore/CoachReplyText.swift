import Foundation

/// Pure text helpers for coach replies:
/// - `live(_:)` parses an arriving reply in one linear pass with no regex so `CoachStreamingText`
///   can draw bold, headings, bullets, links and table rows without flashing raw Markdown marks.
/// - `finished(_:)` inserts a hair space (U+200A) where CommonMark's flanking rules would otherwise
///   break bold delimiters glued to Thai/unspaced text.
public enum CoachReplyText {
    public static let hairSpace: Character = "\u{200A}"
    public struct Run: Equatable, Sendable {
        public enum Style: Equatable, Sendable {
            case text
            case bold
            case heading
        }

        public let style: Style
        public let string: String

        public init(_ style: Style, _ string: String) {
            self.style = style
            self.string = string
        }
    }

    public struct Line: Equatable, Sendable {
        public let isHeading: Bool
        public let runs: [Run]

        public init(isHeading: Bool = false, runs: [Run]) {
            self.isHeading = isHeading
            self.runs = runs
        }
    }

    /// Parses streaming Markdown into lines of styled plain runs in one linear pass (no regex).
    public static func live(_ raw: String) -> [Line] {
        guard !raw.isEmpty else { return [] }
        let rawLines = raw.split(separator: "\n", omittingEmptySubsequences: false)
        var result: [Line] = []
        result.reserveCapacity(rawLines.count)

        let lastIndex = rawLines.count - 1
        for (lineIdx, rawLine) in rawLines.enumerated() {
            let isLastLine = lineIdx == lastIndex
            if let line = parseLine(rawLine, isLastLine: isLastLine) {
                result.append(line)
            }
        }
        return result
    }

    /// Returns `nil` when a line should be hidden completely (for example a table separator row or a
    /// half-arrived heading/table prefix at the end of the stream).
    private static func parseLine(_ rawLine: Substring, isLastLine: Bool) -> Line? {
        if rawLine.isEmpty {
            return Line(isHeading: false, runs: [])
        }

        let trimmedStart = dropLeadingSpaces(rawLine)

        // Table separator row (e.g. `| --- | :---: |` or a partial `|---` while streaming).
        if isTableSeparatorRow(trimmedStart) {
            return nil
        }

        // Table data/header row starting with `|`.
        if trimmedStart.first == "|" {
            guard let joined = formatTableRow(trimmedStart) else { return nil }
            let runs = parseInline(joined[...], isHeading: false, isLastLine: isLastLine)
            return Line(isHeading: false, runs: runs)
        }

        // Heading: 1...6 `#` followed by space, or only `#`s at the end of the stream.
        if let headingBody = stripHeadingPrefix(trimmedStart, isLastLine: isLastLine) {
            let runs = parseInline(headingBody, isHeading: true, isLastLine: isLastLine)
            guard !runs.isEmpty else { return nil }
            return Line(isHeading: true, runs: runs)
        }

        // Unordered list item: `- ` or `* `. Preserve any leading indentation before the bullet.
        let indent = rawLine[..<trimmedStart.startIndex]
        if let listBody = stripBulletPrefix(trimmedStart) {
            var runs: [Run] = []
            let prefix = indent + "• "
            runs.append(Run(.text, String(prefix)))
            let inlineRuns = parseInline(listBody, isHeading: false, isLastLine: isLastLine)
            mergeRuns(inlineRuns, into: &runs)
            return Line(isHeading: false, runs: runs)
        }

        let runs = parseInline(rawLine, isHeading: false, isLastLine: isLastLine)
        return Line(isHeading: false, runs: runs)
    }

    private static func dropLeadingSpaces(_ s: Substring) -> Substring {
        var idx = s.startIndex
        while idx < s.endIndex && (s[idx] == " " || s[idx] == "\t") {
            idx = s.index(after: idx)
        }
        return s[idx...]
    }

    private static func isTableSeparatorRow(_ s: Substring) -> Bool {
        guard !s.isEmpty else { return false }
        var hasPipe = false
        var hasDash = false
        for ch in s {
            switch ch {
            case "|": hasPipe = true
            case "-": hasDash = true
            case ":", " ", "\t": break
            default: return false
            }
        }
        // Hide a bare `|` row or any separator-only row like `| --- |` or `|---`.
        return hasPipe && (hasDash || s.allSatisfy { $0 == "|" || $0 == " " || $0 == "\t" })
    }

    private static func formatTableRow(_ s: Substring) -> String? {
        var body = s
        if body.first == "|" {
            body = body.dropFirst()
        }
        var cells: [Substring] = []
        var cellStart = body.startIndex
        var idx = body.startIndex
        while idx < body.endIndex {
            if body[idx] == "|" {
                let cell = trimSpaces(body[cellStart..<idx])
                if !cell.isEmpty {
                    cells.append(cell)
                }
                cellStart = body.index(after: idx)
            }
            idx = body.index(after: idx)
        }
        let tail = trimSpaces(body[cellStart..<body.endIndex])
        if !tail.isEmpty {
            cells.append(tail)
        }
        guard !cells.isEmpty else { return nil }
        return cells.joined(separator: ", ")
    }

    private static func trimSpaces(_ s: Substring) -> Substring {
        var start = s.startIndex
        var end = s.endIndex
        while start < end && (s[start] == " " || s[start] == "\t") {
            start = s.index(after: start)
        }
        while end > start {
            let prev = s.index(before: end)
            if s[prev] == " " || s[prev] == "\t" {
                end = prev
            } else {
                break
            }
        }
        return s[start..<end]
    }

    private static func stripHeadingPrefix(_ s: Substring, isLastLine: Bool) -> Substring? {
        var count = 0
        var idx = s.startIndex
        while idx < s.endIndex && s[idx] == "#" && count < 6 {
            count += 1
            idx = s.index(after: idx)
        }
        guard count > 0 else { return nil }
        if idx < s.endIndex && s[idx] == " " {
            return dropLeadingSpaces(s[s.index(after: idx)...])
        }
        if idx == s.endIndex && (isLastLine || count >= 1) {
            return ""
        }
        return nil
    }

    private static func stripBulletPrefix(_ s: Substring) -> Substring? {
        guard let first = s.first, first == "-" || first == "*" else { return nil }
        let after = s.index(after: s.startIndex)
        guard after < s.endIndex, s[after] == " " else { return nil }
        return s[s.index(after: after)...]
    }

    private static func parseInline(_ s: Substring, isHeading: Bool, isLastLine: Bool) -> [Run] {
        var runs: [Run] = []
        var buffer = ""
        var isBold = false

        func currentStyle() -> Run.Style {
            if isHeading { return .heading }
            return isBold ? .bold : .text
        }

        func flush() {
            guard !buffer.isEmpty else { return }
            let style = currentStyle()
            if let last = runs.last, last.style == style {
                runs[runs.count - 1] = Run(style, last.string + buffer)
            } else {
                runs.append(Run(style, buffer))
            }
            buffer.removeAll(keepingCapacity: true)
        }

        var idx = s.startIndex
        while idx < s.endIndex {
            let ch = s[idx]
            if ch == "*" {
                let next = s.index(after: idx)
                if next < s.endIndex && s[next] == "*" {
                    flush()
                    isBold.toggle()
                    idx = s.index(after: next)
                    continue
                }
                // Hide a single trailing `*` (half-arrived `**`) at the end of the line.
                if next == s.endIndex && isLastLine {
                    break
                }
                // Also hide a single `*` at end of any line right after bold text while streaming.
                if next == s.endIndex && isBold {
                    break
                }
                buffer.append(ch)
                idx = next
                continue
            }

            if ch == "[" {
                if let link = matchLink(from: idx, in: s) {
                    buffer.append(contentsOf: link.label)
                    idx = link.nextIndex
                    continue
                }
            }

            buffer.append(ch)
            idx = s.index(after: idx)
        }
        flush()
        return runs
    }

    private static func matchLink(from start: Substring.Index, in s: Substring) -> (label: Substring, nextIndex: Substring.Index)? {
        let labelStart = s.index(after: start)
        var idx = labelStart
        while idx < s.endIndex && s[idx] != "]" {
            idx = s.index(after: idx)
        }
        guard idx < s.endIndex else { return nil }
        let afterBracket = s.index(after: idx)
        guard afterBracket < s.endIndex, s[afterBracket] == "(" else { return nil }
        let label = s[labelStart..<idx]
        var urlIdx = s.index(after: afterBracket)
        while urlIdx < s.endIndex && s[urlIdx] != ")" {
            urlIdx = s.index(after: urlIdx)
        }
        if urlIdx < s.endIndex {
            return (label, s.index(after: urlIdx))
        }
        // Half-arrived `[label](url` at the end of the line: show label and hide the partial target.
        return (label, s.endIndex)
    }

    /// Inserts hair spaces (U+200A) around `**` delimiters that would otherwise fail CommonMark's
    /// flanking rules in unspaced scripts such as Thai. Leaves code spans, fenced blocks, and plain text intact.
    public static func finished(_ raw: String) -> String {
        guard raw.contains("**") else { return raw }
        var output = ""
        output.reserveCapacity(raw.count)

        let lines = raw.split(separator: "\n", omittingEmptySubsequences: false)
        var inFence = false
        var fenceChar: Character = "`"
        var fenceLength = 0

        for (lineIndex, line) in lines.enumerated() {
            if lineIndex > 0 { output.append("\n") }

            let trimmed = dropLeadingSpaces(line)
            if inFence {
                output.append(contentsOf: line)
                if isClosingFence(trimmed, char: fenceChar, minLength: fenceLength) {
                    inFence = false
                }
                continue
            }
            if let fence = openingFence(trimmed) {
                inFence = true
                fenceChar = fence.char
                fenceLength = fence.length
                output.append(contentsOf: line)
                continue
            }

            output.append(contentsOf: fixFinishedLine(line))
        }
        return output
    }

    private static func openingFence(_ s: Substring) -> (char: Character, length: Int)? {
        guard let first = s.first, first == "`" || first == "~" else { return nil }
        var count = 0
        var idx = s.startIndex
        while idx < s.endIndex && s[idx] == first {
            count += 1
            idx = s.index(after: idx)
        }
        return count >= 3 ? (first, count) : nil
    }

    private static func isClosingFence(_ s: Substring, char: Character, minLength: Int) -> Bool {
        var count = 0
        var idx = s.startIndex
        while idx < s.endIndex && s[idx] == char {
            count += 1
            idx = s.index(after: idx)
        }
        guard count >= minLength else { return false }
        return s[idx...].allSatisfy { $0 == " " || $0 == "\t" }
    }

    private static func fixFinishedLine(_ line: Substring) -> String {
        guard line.contains("**") else { return String(line) }
        var result = ""
        result.reserveCapacity(line.count)
        // Which mark this is decides the side that needs air: "(**8 min**)" is fine as it stands.
        var isOpen = false

        var idx = line.startIndex
        while idx < line.endIndex {
            let ch = line[idx]

            // Skip inline code spans with exact matching backtick count.
            if ch == "`" {
                var tickEnd = idx
                var tickCount = 0
                while tickEnd < line.endIndex && line[tickEnd] == "`" {
                    tickCount += 1
                    tickEnd = line.index(after: tickEnd)
                }
                if let closeEnd = findClosingBackticks(from: tickEnd, count: tickCount, in: line) {
                    result.append(contentsOf: line[idx..<closeEnd])
                    idx = closeEnd
                    continue
                } else {
                    result.append(contentsOf: line[idx..<tickEnd])
                    idx = tickEnd
                    continue
                }
            }

            if ch == "*" {
                let second = line.index(after: idx)
                if second < line.endIndex && line[second] == "*" {
                    let after = line.index(after: second)
                    let prevChar = idx > line.startIndex ? line[line.index(before: idx)] : nil
                    let nextChar = after < line.endIndex ? line[after] : nil

                    let prevIsPunct = prevChar.map(isCommonMarkPunctuation) ?? false
                    let nextIsPunct = nextChar.map(isCommonMarkPunctuation) ?? false
                    let prevIsWordLike = prevChar.map { !isCommonMarkWhitespace($0) && !isCommonMarkPunctuation($0) } ?? false
                    let nextIsWordLike = nextChar.map { !isCommonMarkWhitespace($0) && !isCommonMarkPunctuation($0) } ?? false

                    if !isOpen && prevIsWordLike && nextIsPunct {
                        result.append(hairSpace)
                    }
                    result.append("**")
                    if isOpen && prevIsPunct && nextIsWordLike {
                        result.append(hairSpace)
                    }
                    isOpen.toggle()
                    idx = after
                    continue
                }
            }

            result.append(ch)
            idx = line.index(after: idx)
        }
        return result
    }

    private static func findClosingBackticks(from start: Substring.Index, count: Int, in line: Substring) -> Substring.Index? {
        var idx = start
        while idx < line.endIndex {
            if line[idx] == "`" {
                var runEnd = idx
                var runCount = 0
                while runEnd < line.endIndex && line[runEnd] == "`" {
                    runCount += 1
                    runEnd = line.index(after: runEnd)
                }
                if runCount == count {
                    return runEnd
                }
                idx = runEnd
            } else {
                idx = line.index(after: idx)
            }
        }
        return nil
    }

    private static func isCommonMarkWhitespace(_ ch: Character) -> Bool {
        ch.unicodeScalars.allSatisfy { $0.properties.isWhitespace }
    }

    private static func isCommonMarkPunctuation(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first else { return false }
        // CommonMark counts every ASCII sign as punctuation, "+" and "~" included.
        if scalar.isASCII { return !scalar.properties.isAlphabetic && !scalar.properties.isWhitespace && !("0"..."9").contains(scalar) }
        switch scalar.properties.generalCategory {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation,
             .initialPunctuation, .finalPunctuation, .otherPunctuation:
            return true
        default:
            return false
        }
    }

    private static func mergeRuns(_ incoming: [Run], into target: inout [Run]) {
        for run in incoming {
            if let last = target.last, last.style == run.style {
                target[target.count - 1] = Run(run.style, last.string + run.string)
            } else {
                target.append(run)
            }
        }
    }
}
