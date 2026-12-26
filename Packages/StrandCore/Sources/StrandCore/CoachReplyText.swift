import Foundation

/// Pure text helpers for coach replies:
/// - `live(_:)` parses an arriving reply in one linear pass with no regex so `CoachStreamingText`
///   can draw bold, headings, bullets, links and table rows without flashing raw Markdown marks.
public enum CoachReplyText {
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
