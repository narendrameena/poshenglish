import Foundation

/// Word-by-word comparison of a sentence with a corrected version of it.
///
/// A proofread sentence usually differs from the original in a few places.
/// Finding those places lets each one be marked and accepted by itself, and
/// lets the changed words stand out when the whole sentence is on offer.
public enum SentenceDiff {
    /// One run of words to replace.
    public struct Hunk: Equatable, Sendable {
        /// Where the words sit in the original sentence (UTF-16 offsets).
        public let range: NSRange
        public let replacement: String

        public init(range: NSRange, replacement: String) {
            self.range = range
            self.replacement = replacement
        }
    }

    private struct Token {
        let text: String
        let range: NSRange
    }

    /// The smallest set of replacements that turns `original` into `corrected`.
    /// Empty when the two differ only in spacing.
    public static func hunks(from original: String, to corrected: String) -> [Hunk] {
        let before = tokens(in: original)
        let after = tokens(in: corrected)
        guard !before.isEmpty, !after.isEmpty else { return [] }

        struct Draft {
            var from: Int
            var to: Int
            var words: [String]
        }
        var drafts: [Draft] = []
        var i = 0
        var j = 0
        for (matchI, matchJ) in matches(before, after) + [(before.count, after.count)] {
            defer {
                i = matchI + 1
                j = matchJ + 1
            }
            guard matchI > i || matchJ > j else { continue }
            var draft = Draft(from: i, to: matchI, words: after[j..<matchJ].map(\.text))
            if draft.from == draft.to || draft.words.isEmpty {
                // Words added or removed: take a neighbouring word along, so
                // the spacing around the change stays right.
                if draft.from > 0 {
                    if var last = drafts.last, last.to >= draft.from {
                        last.to = max(last.to, draft.to)
                        last.words += draft.words
                        drafts[drafts.count - 1] = last
                        continue
                    }
                    draft.from -= 1
                    draft.words.insert(before[draft.from].text, at: 0)
                } else if draft.to < before.count {
                    draft.words.append(before[draft.to].text)
                    draft.to += 1
                } else {
                    continue
                }
            }
            drafts.append(draft)
        }

        return drafts.map { draft in
            let start = before[draft.from].range.location
            let end = NSMaxRange(before[draft.to - 1].range)
            return Hunk(
                range: NSRange(location: start, length: end - start),
                replacement: draft.words.joined(separator: " ")
            )
        }
    }

    /// The words of `revised` that are not in `original`, as ranges in `revised`.
    public static func changedRanges(from original: String, to revised: String) -> [NSRange] {
        let before = tokens(in: original)
        let after = tokens(in: revised)
        let kept = Set(matches(before, after).map { $0.1 })
        return after.enumerated().compactMap { kept.contains($0.offset) ? nil : $0.element.range }
    }

    /// Whether `corrected` is believably a tidied version of `original`,
    /// rather than an answer to it, a refusal, or something else entirely.
    public static func isPlausibleCorrection(of original: String, corrected: String) -> Bool {
        let source = original.trimmingCharacters(in: .whitespacesAndNewlines)
        let result = corrected.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty, !result.isEmpty, !result.contains("\n") else { return false }
        let ratio = Double(result.count) / Double(source.count)
        guard ratio >= 0.5, ratio <= 1.6 else { return false }
        // A question stays a question; a statement does not become one.
        if source.hasSuffix("?") != result.hasSuffix("?"), source.hasSuffix("?") {
            return false
        }

        let before = words(in: source)
        let after = words(in: result)
        guard !before.isEmpty, !after.isEmpty else { return false }
        let recognised = after.filter { word in
            before.contains { isNearly($0, word) }
        }.count
        let covered = before.filter { word in
            after.contains { isNearly($0, word) }
        }.count
        return Double(recognised) / Double(after.count) >= 0.5
            && Double(covered) / Double(before.count) >= 0.5
    }

    // MARK: - Private

    private static func tokens(in text: String) -> [Token] {
        let source = text as NSString
        var tokens: [Token] = []
        var start = -1
        func close(at index: Int) {
            guard start >= 0 else { return }
            let range = NSRange(location: start, length: index - start)
            tokens.append(Token(text: source.substring(with: range), range: range))
            start = -1
        }
        for index in 0..<source.length {
            let unit = source.character(at: index)
            if unit == 32 || unit == 9 || unit == 10 || unit == 13 || unit == 0xA0 {
                close(at: index)
            } else if start < 0 {
                start = index
            }
        }
        close(at: source.length)
        return tokens
    }

    /// Longest common run of words, as pairs of positions in the two lists.
    private static func matches(_ before: [Token], _ after: [Token]) -> [(Int, Int)] {
        let n = before.count
        let m = after.count
        guard n > 0, m > 0, n <= 400, m <= 400 else { return [] }
        var table = [Int](repeating: 0, count: (n + 1) * (m + 1))
        let width = m + 1
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                table[i * width + j] = before[i].text == after[j].text
                    ? table[(i + 1) * width + j + 1] + 1
                    : max(table[(i + 1) * width + j], table[i * width + j + 1])
            }
        }
        var pairs: [(Int, Int)] = []
        var i = 0
        var j = 0
        while i < n, j < m {
            if before[i].text == after[j].text {
                pairs.append((i, j))
                i += 1
                j += 1
            } else if table[(i + 1) * width + j] >= table[i * width + j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
        return pairs
    }

    private static func words(in text: String) -> [String] {
        text.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "’" })
            .map(String.init)
    }

    /// True when two words are the same or one is a likely misspelling of the other.
    private static func isNearly(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let left = Array(a.unicodeScalars)
        let right = Array(b.unicodeScalars)
        guard !left.isEmpty, !right.isEmpty else { return false }
        let allowed = max(1, max(left.count, right.count) / 3)
        guard abs(left.count - right.count) <= allowed else { return false }
        // Edit distance, one row at a time.
        var previous = Array(0...right.count)
        for i in 1...left.count {
            var current = [Int](repeating: 0, count: right.count + 1)
            current[0] = i
            for j in 1...right.count {
                let cost = left[i - 1] == right[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            previous = current
        }
        return previous[right.count] <= allowed
    }
}
