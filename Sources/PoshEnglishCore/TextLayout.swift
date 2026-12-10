import Foundation

/// Keeps the layout of a text while its words are rewritten.
///
/// A text is taken apart into units. Each unit is one paragraph's words on a
/// single line, with what stands in front of them (indentation, a list mark)
/// and what follows them (spaces, the line break) held apart. A rewrite only
/// ever touches the words. Putting the units together again gives back every
/// line break, blank line, list mark and indent exactly as it was written.
public enum TextLayout {
    /// What a unit holds, which decides what may be done to it.
    public enum Kind: Sendable, Equatable {
        /// An empty line.
        case blank
        /// Not the writer's prose at all: code, a web address by itself, a
        /// table row, a signature, the message being replied to. It is never
        /// touched, whatever is asked.
        case fixed
        /// A heading or a quoted line. It has words, and can be put into
        /// another language, but in a longer text it is not rewritten.
        case aside
        /// A few words: a greeting, a sign-off, a short item in a list. It
        /// is tidied by the rules, never handed to a model, which is apt to
        /// answer a line of two words instead of rewriting it.
        case brief
        /// A paragraph of prose, for rewriting.
        case prose
    }

    /// One paragraph, or one line that is not for rewriting.
    public struct Unit: Sendable, Equatable {
        /// Indentation and any list mark, exactly as written.
        public let lead: String
        /// The words, on one line. Empty for a blank line.
        public let body: String
        /// Spaces after the words, and the line break that ends the unit.
        public let tail: String
        public let kind: Kind
        /// Set for a paragraph that was wrapped over several lines, so that
        /// it can be wrapped the same way again.
        public let wrap: Wrap?
        /// The unit exactly as it was written.
        public let original: String

        /// Whether the words are a paragraph worth rewriting.
        public var isProse: Bool { kind == .prose }
        /// Whether the unit has words in it at all: anything but a blank
        /// line and what is fixed.
        public var isWords: Bool { kind == .prose || kind == .brief || kind == .aside }
    }

    /// How a wrapped paragraph was laid out.
    public struct Wrap: Sendable, Equatable {
        /// The column its lines were wrapped at, in characters.
        public let width: Int
        /// What each line after the first began with.
        public let indent: String
        /// The line break between its lines.
        public let lineEnd: String

        public init(width: Int, indent: String, lineEnd: String) {
            self.width = width
            self.indent = indent
            self.lineEnd = lineEnd
        }
    }

    // MARK: - Taking apart and putting together

    /// Takes `text` apart. Joining every unit's `original` gives `text` back
    /// exactly, whatever it holds.
    public static func units(of text: String) -> [Unit] {
        let lines = Self.lines(of: text)
        let wrapping = Self.wrapping(of: lines)
        var units: [Unit] = []
        var index = 0
        while index < lines.count {
            let first = lines[index]
            // A wrapped paragraph runs on over the lines that follow.
            var count = 1
            if first.isOwnWords {
                while index + count < lines.count,
                      runsOn(lines, from: index + count - 1, first: index, count: count, wrapping: wrapping) {
                    count += 1
                }
            }
            guard count > 1 else {
                units.append(Unit(
                    lead: first.indent + first.mark,
                    body: first.body,
                    tail: first.trailing + first.ending,
                    kind: first.kind,
                    wrap: nil,
                    original: first.raw
                ))
                index += 1
                continue
            }
            let run = lines[index..<(index + count)]
            var body = ""
            for line in run {
                if body.isEmpty {
                    body = line.body
                } else if endsOnHyphen(body), startsSmall(line.body) {
                    // A word broken over two lines goes back together.
                    body += line.body
                } else {
                    body += " " + line.body
                }
            }
            let last = lines[index + count - 1]
            units.append(Unit(
                lead: first.indent + first.mark,
                body: body,
                tail: last.trailing + last.ending,
                kind: isProse(body) ? .prose : .brief,
                wrap: Wrap(
                    width: wrapping.fill,
                    indent: lines[index + 1].indent,
                    lineEnd: first.ending.isEmpty ? "\n" : first.ending
                ),
                original: run.map(\.raw).joined()
            ))
            index += count
        }
        return units
    }

    /// A unit with other words in place of its own, laid out as the unit was.
    /// The words go on the unit's one line, or are wrapped as its lines were.
    public static func rendering(_ unit: Unit, with words: String) -> String {
        let flat = words
            .split(whereSeparator: { $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !flat.isEmpty, flat != unit.body else { return unit.original }
        guard let wrap = unit.wrap, wrap.width > wrap.indent.count + 8 else {
            return unit.lead + flat + unit.tail
        }
        var lines: [String] = []
        var line = unit.lead
        var hasWords = false
        for word in flat.split(separator: " ") {
            if hasWords, line.count + 1 + word.count > wrap.width {
                lines.append(line)
                line = wrap.indent + word
            } else {
                line += (hasWords ? " " : "") + word
            }
            hasWords = true
        }
        lines.append(line)
        return lines.joined(separator: wrap.lineEnd) + unit.tail
    }

    /// `text` without blank lines at either end and without spaces after its
    /// last word, but with the first line's own indentation left in place.
    public static func withoutBlankEnds(_ text: String) -> String {
        guard let firstWord = text.firstIndex(where: { !$0.isWhitespace }),
              let lastWord = text.lastIndex(where: { !$0.isWhitespace }) else { return "" }
        var start = firstWord
        while start > text.startIndex {
            let before = text.index(before: start)
            if text[before].isNewline { break }
            start = before
        }
        return String(text[start...lastWord])
    }

    /// Where the words of each indented or marked line begin: the line's
    /// place in `text` and the length of what stands in front of its words,
    /// both in UTF-16 units. For showing a long list item with its second
    /// line under the first, not under the mark.
    public static func leads(in text: String) -> [(line: NSRange, lead: Int)] {
        var found: [(line: NSRange, lead: Int)] = []
        var location = 0
        for line in lines(of: text) {
            let length = line.raw.utf16.count
            let lead = line.indent.utf16.count + line.mark.utf16.count
            if lead > 0, !line.body.isEmpty {
                found.append((line: NSRange(location: location, length: length - line.ending.utf16.count), lead: lead))
            }
            location += length
        }
        return found
    }

    // MARK: - What counts as prose

    /// A few words at least, mostly letters, and not a line of code. Web
    /// addresses, file names and the like are not counted as words: a line
    /// has to have prose of its own besides them.
    public static func isProse(_ words: String) -> Bool {
        guard words.count >= 12, !isCodeLine(words) else { return false }
        let plain = withoutFixedTokens(words)
        var visible = 0
        var letters = 0
        for scalar in plain.unicodeScalars where !scalar.properties.isWhitespace {
            visible += 1
            if scalar.properties.isAlphabetic {
                letters += 1
            }
        }
        let wordCount = plain
            .split(whereSeparator: { $0.isWhitespace })
            .filter { $0.contains(where: \.isLetter) }
            .count
        return wordCount >= 3 && letters * 10 >= visible * 6
    }

    /// A line that is code from end to end: a command, an assignment, a
    /// table row, a line of markup. Prose that merely mentions a file or a
    /// web address is not code; see `fixedTokens(in:)` for those.
    public static func isCodeLine(_ words: String) -> Bool {
        if codeLine.firstMatch(in: words) != nil {
            return true
        }
        // An equals sign in a short line is an assignment, not a sentence.
        if words.contains("="), words.split(whereSeparator: { $0.isWhitespace }).count <= 10 {
            return true
        }
        guard let command = commandStart.firstMatch(in: words) else { return false }
        // "git status", or "git commit -m …": a command by its shortness or
        // by its flags, paths and pipes. "git is what we use here" is prose.
        let rest = (words as NSString).substring(from: NSMaxRange(command.range))
        return rest.split(whereSeparator: { $0.isWhitespace }).count <= 3 || commandSigns.firstMatch(in: rest) != nil
    }

    private static let codeLine = Pattern([
        // A shell prompt, a comment, a shebang, a tag at the start.
        #"^\s*(?:\$\s|>>>\s|#!|//|/\*|<!--|</?[A-Za-z][\w-]*[\s>/])"#,
        // Ends as code does, or is a closing brace.
        #"[{}]\s*$"#, #"\)\s*;\s*$"#,
        // A | table | row.
        #"^\s*\|.*\|\s*$"#,
        // "key": value
        #"^\s*(?:"[^"]+"|'[^']+')\s*:"#,
        // import numpy as np, return x, def run(job):
        #"^\s*(?:import|from|return|def|class|func|function|let|var|const|package|using|#include)\s+[\w.*{}"'<>/-]+\s*"#
            + #"(?:$|[;:({=,]|as\s|import\s)"#
    ].joined(separator: "|"))

    private static let commandStart = Pattern(
        #"^\s*(?:sudo\s+)?(?:git|npm|npx|pnpm|yarn|pip3?|brew|cd|ls|docker|kubectl|curl|wget|ssh|scp|python3?|conda|"#
            + #"apt(?:-get)?|chmod|chown|mkdir|grep|bash|zsh|Rscript)(?=\s|$)"#
    )

    private static let commandSigns = Pattern(#"(?:^|\s)--?[A-Za-z]|[|<>&$~]|\S/\S|\w\.\w"#)

    // MARK: - What a rewrite must keep exactly

    /// The parts of `text` that only mean anything as they stand: web and
    /// email addresses, @names and #tags, file names and paths, names of
    /// things in code, placeholders. A rewrite has to hand every one of
    /// them back unchanged.
    public static func fixedTokens(in text: String) -> [String] {
        let source = text as NSString
        return fixedToken.matches(in: text).map { source.substring(with: $0.range) }
    }

    /// Whether every fixed token of `original` is still in `rewrite`, to the letter.
    public static func keepsFixedTokens(_ rewrite: String, of original: String) -> Bool {
        fixedTokens(in: original).allSatisfy { rewrite.contains($0) }
    }

    private static func withoutFixedTokens(_ text: String) -> String {
        fixedToken.expression.stringByReplacingMatches(
            in: text,
            range: NSRange(location: 0, length: (text as NSString).length),
            withTemplate: " "
        )
    }

    private static let fixedToken = Pattern([
        // Web addresses, without the full stop or comma that follows one.
        #"(?:\b[A-Za-z][A-Za-z0-9+.-]*://|\bwww\.)[^\s<>"'”’)\]]*[^\s<>"'”’)\].,;:!?]"#,
        // Email addresses.
        #"\b[\w.+-]+@[\w-]+(?:\.[\w-]+)+"#,
        // Anything in `backticks`.
        "`[^`\\n]+`",
        // Paths: /usr/local/bin, ~/notes/today.md, ./build/run
        #"(?<![\w/.])(?:~|\.{1,2})?/(?:[\w.@%+-]+/)+(?:[\w.@%+-]*[\w@%+-])?"#,
        // @names and #tags.
        #"(?<![\w@.])@[A-Za-z0-9_](?:[\w.-]*[A-Za-z0-9_])?"#,
        #"(?<![\w#&])#[A-Za-z](?:[\w-]*[A-Za-z0-9_])?"#,
        // snake_case names, and calls such as render(page), but not "file(s)".
        #"\b[A-Za-z0-9]+(?:_[A-Za-z0-9]+)+\b"#,
        #"\b[A-Za-z_][\w.]*\((?!e?s\))[^()\n]*\)"#,
        // Ticket and standard numbers: ABC-123, UTF-8.
        #"\b[A-Z][A-Z0-9]{1,9}-\d+\b"#,
        // $HOME, ${name}, {name}, {{name}}, <int>, <@U123>.
        #"\$\{?[A-Za-z_]\w*\}?"#,
        #"\{\{[^{}\n]+\}\}|\{[A-Za-z_]\w*\}"#,
        #"<[^<>\s][^<>\n]*>"#,
        // Flags of a command: -v, --dry-run, --name=value.
        #"(?<![\w.-])--?[A-Za-z][\w-]*(?:=\S+)?"#,
        // Sites and files by their endings.
        #"\b\w[\w-]*(?:\.\w[\w-]*)*\.(?:com|org|net|io|edu|gov|uk|dev|app|ai|py|js|ts|swift|json|md|txt|csv|tsv"#
            + #"|pdf|docx?|xlsx?|pptx?|png|jpe?g|gif|html?|css|sh|ya?ml|zip|ipynb|log)\b"#
    ].joined(separator: "|"))

    /// A compiled pattern. It is never changed once made, so it is safe to
    /// share between threads.
    private struct Pattern: @unchecked Sendable {
        let expression: NSRegularExpression

        /// The patterns here are fixed ones, so they cannot fail to compile.
        init(_ pattern: String, options: NSRegularExpression.Options = []) {
            expression = (try? NSRegularExpression(pattern: pattern, options: options)) ?? NSRegularExpression()
        }

        func firstMatch(in text: String) -> NSTextCheckingResult? {
            expression.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length))
        }

        func matches(in text: String) -> [NSTextCheckingResult] {
            expression.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
        }
    }

    // MARK: - Lines

    private struct Line {
        /// The line exactly as written, its line break included.
        let raw: String
        let indent: String
        /// A list mark, a heading's hashes or a quotation's angle, with the spaces after it.
        let mark: String
        let body: String
        /// Spaces after the words.
        let trailing: String
        /// The line break, or nothing at the end of the text.
        let ending: String
        /// What the line is, taken by itself.
        let kind: Kind
        /// Characters in the line, without its line break or trailing spaces.
        let width: Int

        /// The writer's own running text: what a paragraph is made of.
        var isOwnWords: Bool { kind == .prose || kind == .brief }
    }

    /// A list mark or a heading's hashes with the spaces after it, or the
    /// angle brackets of a quoted line.
    private static let markPattern = Pattern(
        #"^(?:(?:[-*+•‣◦▪●○·–—]|\d{1,3}[.)]|\(\d{1,3}\)|[A-Za-z]\)|\([A-Za-z]\)|#{1,6})"#
            + #"(?:[ \t\u00A0]+\[[ xX]\])?[ \t\u00A0]+|>(?:[ \t]*>)*[ \t]*)"#
    )

    /// The line over a message that is being replied to or sent on: all
    /// that follows it is someone else's.
    private static let quotedFrom = Pattern(
        #"^(?:-{2,}\s*(?:Original|Forwarded) Message\s*-{2,}|Begin forwarded message:|On\s.{4,160}\swrote:)$"#,
        options: [.caseInsensitive]
    )
    private static let headerFrom = Pattern(#"^From:\s+\S"#)
    private static let headerNext = Pattern(#"^(?:Sent|Date|To|Cc|Subject):\s"#)

    private static func lines(of text: String) -> [Line] {
        // Each line in its parts: indentation, words, spaces after, line break.
        var parts: [(raw: String, indent: String, words: String, trailing: String, ending: String)] = []
        var start = text.startIndex
        while start < text.endIndex {
            let rest = text[start...]
            let breakAt = rest.firstIndex(where: { $0.isNewline })
            let content = breakAt.map { rest[..<$0] } ?? rest
            let ending = breakAt.map { String(text[$0]) } ?? ""
            let next = breakAt.map { text.index(after: $0) } ?? text.endIndex
            let raw = String(text[start..<next])
            start = next

            let indent = String(content.prefix(while: { $0.isWhitespace }))
            var words = String(content.dropFirst(indent.count))
            let trailing = String(words.reversed().prefix(while: { $0.isWhitespace }).reversed())
            words = String(words.dropLast(trailing.count))
            parts.append((raw: raw, indent: indent, words: words, trailing: trailing, ending: ending))
        }

        // A signature, or the message being replied to: from there to the
        // end, nothing is the writer's running text.
        var fixedFrom = parts.count
        for (index, part) in parts.enumerated() {
            if part.indent.isEmpty, part.words == "--",
               parts[(index + 1)...].filter({ !$0.words.isEmpty }).count <= 10 {
                fixedFrom = index
                break
            }
            if quotedFrom.firstMatch(in: part.words) != nil {
                fixedFrom = index
                break
            }
            if headerFrom.firstMatch(in: part.words) != nil,
               parts[(index + 1)...].prefix(4).contains(where: { headerNext.firstMatch(in: $0.words) != nil }) {
                fixedFrom = index
                break
            }
        }

        var lines: [Line] = []
        var fenced = false
        for (index, part) in parts.enumerated() {
            var words = part.words
            // A fenced block of code: its fences and all between them stay as written.
            let isFence = words.hasPrefix("```") || words.hasPrefix("~~~")
            let inFence = fenced || isFence
            if isFence {
                fenced.toggle()
            }
            var mark = ""
            var kind = Kind.blank
            if words.isEmpty {
                kind = .blank
            } else if inFence || index >= fixedFrom {
                kind = .fixed
            } else {
                if let match = markPattern.firstMatch(in: words) {
                    mark = (words as NSString).substring(with: match.range)
                    words = (words as NSString).substring(from: NSMaxRange(match.range))
                }
                let hasLetters = withoutFixedTokens(words).unicodeScalars.contains { $0.properties.isAlphabetic }
                if !hasLetters || isCodeLine(words) {
                    kind = .fixed
                } else if mark.hasPrefix("#") || mark.hasPrefix(">") {
                    kind = .aside
                } else {
                    kind = isProse(words) ? .prose : .brief
                }
            }
            lines.append(Line(
                raw: part.raw,
                indent: part.indent,
                mark: mark,
                body: words,
                trailing: part.trailing,
                ending: part.ending,
                kind: kind,
                width: part.indent.count + mark.count + words.count
            ))
        }
        return lines
    }

    // MARK: - Wrapped paragraphs

    /// What the text shows about how it was wrapped, if it was.
    private struct Wrapping {
        /// The column the lines were filled to. Nought when there is no sign of one.
        var fill = 0
        /// Wrapped by a program at a fixed column, as plain-text email is:
        /// every line but the last of a paragraph is full to the column.
        var byColumn = false
        /// Wrapped where the lines of a page ended, as text copied from a
        /// PDF is: lines of much the same length that stop in mid-sentence.
        var byEye = false
    }

    private static func wrapping(of lines: [Line]) -> Wrapping {
        var wrapping = Wrapping()
        // The column shows as the greatest width that two lines or more
        // come up to. One very long line by itself is no sign of it.
        let widths = lines.filter { $0.isOwnWords && $0.width <= 140 }.map(\.width).sorted(by: >)
        for (place, width) in widths.enumerated().dropLast() where width - widths[place + 1] <= 12 {
            wrapping.fill = width
            break
        }
        guard wrapping.fill >= 40 else { return Wrapping() }

        var near = 0
        var full = 0
        var open = 0
        var carried = 0
        for index in lines.indices.dropLast() {
            let line = lines[index]
            let next = lines[index + 1]
            guard line.isOwnWords, mayFollow(next, line), isNear(line, fill: wrapping.fill) else { continue }
            near += 1
            if isFull(line, before: next, fill: wrapping.fill) {
                full += 1
            }
            if stopsMidSentence(line) {
                open += 1
                if carriesOn(line, into: next) {
                    carried += 1
                }
            }
        }
        // Someone who writes in whole sentences, with capitals and full
        // stops. Lines of hurried typing that merely happen to be of a
        // length are told apart from wrapped prose by this.
        let careful = startsWithCapitals(lines) && (sentenceEnds(in: lines) >= 1 || endsWithFullStop(lines))
        // Wrapped at a column: nearly every long line is full to it, so
        // that the first word of the next line would not have fitted.
        wrapping.byColumn = full * 4 >= near * 3 && (full >= 3 || (full >= 2 && careful && open >= 1))
        // Wrapped by eye: written in whole sentences, and yet most of the
        // long lines stop in the middle of one and the next carries on.
        wrapping.byEye = careful && carried >= 2 && open * 3 >= near * 2
        return wrapping.byColumn || wrapping.byEye ? wrapping : Wrapping()
    }

    /// Whether the paragraph that began at line `first` and has `count`
    /// lines so far runs on from its last line into the next. Short lines
    /// are never joined, so a list of brief thoughts, one to a line, stays
    /// a list, and so does a text whose lines show no sign of wrapping.
    private static func runsOn(_ lines: [Line], from index: Int, first: Int, count: Int, wrapping: Wrapping) -> Bool {
        guard wrapping.fill > 0, index + 1 < lines.count else { return false }
        let line = lines[index]
        let next = lines[index + 1]
        guard next.isOwnWords, next.mark.isEmpty, isNear(line, fill: wrapping.fill) else { return false }
        // The lines of one paragraph start level with each other, or level
        // with the words after its list mark.
        if count > 1 {
            guard next.indent == lines[first + 1].indent else { return false }
        } else {
            guard mayFollow(next, lines[first]) else { return false }
        }
        if wrapping.byColumn, isFull(line, before: next, fill: wrapping.fill) {
            return true
        }
        return wrapping.byEye && stopsMidSentence(line)
    }

    /// Whether `next` could be the second line of a paragraph that `line` begins.
    private static func mayFollow(_ next: Line, _ line: Line) -> Bool {
        next.isOwnWords && next.mark.isEmpty
            && (next.indent == line.indent || next.indent.count == line.indent.count + line.mark.count)
    }

    /// Long enough to have been wrapped: within a fifth of the column.
    private static func isNear(_ line: Line, fill: Int) -> Bool {
        line.width <= fill && line.width * 5 >= fill * 4
    }

    /// Full to the column: the first word of the next line would not have fitted.
    private static func isFull(_ line: Line, before next: Line, fill: Int) -> Bool {
        fill <= 100 && line.width + 1 + next.body.prefix(while: { !$0.isWhitespace }).count > fill
    }

    private static func stopsMidSentence(_ line: Line) -> Bool {
        let closers: Set<Character> = ["\"", "'", "”", "’", ")", "]"]
        guard let last = line.body.last(where: { !closers.contains($0) }) else { return false }
        return !".!?:;…".contains(last)
    }

    /// The next line carries straight on: with a small letter, or after a
    /// comma or a word such as "the" or "and" that cannot end a sentence.
    private static func carriesOn(_ line: Line, into next: Line) -> Bool {
        if startsSmall(next.body) || line.body.hasSuffix(",") {
            return true
        }
        let lastWord = line.body
            .split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "’" })
            .last
            .map { $0.lowercased() } ?? ""
        return carryingWords.contains(lastWord)
    }

    /// How many sentences end inside the writer's own lines as written
    /// English does: a full stop, a space, then a capital letter.
    private static func sentenceEnds(in lines: [Line]) -> Int {
        lines.filter(\.isOwnWords).reduce(0) { $0 + sentenceEnd.matches(in: $1.body).count }
    }

    private static let sentenceEnd = Pattern(#"[.!?]["”’)\]]*\s+["“‘(\[]*[A-Z]"#)

    /// Whether every block of the writer's own lines, the first and each
    /// one after a blank line, starts with something other than a small letter.
    private static func startsWithCapitals(_ lines: [Line]) -> Bool {
        var seen = false
        for (index, line) in lines.enumerated() where line.isOwnWords {
            guard index == 0 || lines[index - 1].kind == .blank else { continue }
            seen = true
            if startsSmall(line.body) {
                return false
            }
        }
        return seen
    }

    /// Whether the last of the writer's own lines ends a sentence.
    private static func endsWithFullStop(_ lines: [Line]) -> Bool {
        guard let last = lines.last(where: \.isOwnWords) else { return false }
        let closers: Set<Character> = ["\"", "'", "”", "’", ")", "]"]
        guard let end = last.body.last(where: { !closers.contains($0) }) else { return false }
        return ".!?".contains(end)
    }

    private static func startsSmall(_ words: String) -> Bool {
        words.first?.isLowercase ?? false
    }

    private static func endsOnHyphen(_ words: String) -> Bool {
        guard words.count >= 2, words.hasSuffix("-") else { return false }
        return words[words.index(words.endIndex, offsetBy: -2)].isLetter
    }

    /// Words that a sentence does not end on.
    private static let carryingWords: Set<String> = [
        "the", "a", "an", "of", "to", "and", "or", "in", "on", "for", "with", "that", "is", "are", "was",
        "were", "by", "at", "from", "as", "but", "which", "who", "will", "would", "can", "could", "should",
        "have", "has", "had", "be", "been", "not", "our", "your", "their", "his", "her", "its", "my", "this",
        "these", "those", "if", "when", "because", "than", "into", "about", "very"
    ]
}
