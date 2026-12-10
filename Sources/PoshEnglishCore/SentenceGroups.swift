import Foundation

/// A sentence with something to put right in it.
public struct SentenceGroup: Sendable, Equatable {
    /// The sentence itself, without the spaces around it.
    public let sentence: NSRange
    /// The sentence together with anything found just outside it, such as
    /// spaces doubled in front of it. This is what a correction of the whole
    /// sentence replaces. Nearly always the same as `sentence`.
    public let extent: NSRange
    /// What was found, in the order it is written.
    public let suggestions: [WritingSuggestion]

    public init(sentence: NSRange, extent: NSRange, suggestions: [WritingSuggestion]) {
        self.sentence = sentence
        self.extent = extent
        self.suggestions = suggestions
    }

    /// The suggestions that come with a replacement to click.
    public var fixes: [WritingSuggestion] {
        suggestions.filter { !$0.isAdvisory }
    }
}

extension LocalWritingAnalyser {
    /// The sentences of `text` that hold at least one of `suggestions`, in
    /// the order they are written. Each suggestion goes to the sentence it
    /// starts in; one that starts in the space between two sentences goes to
    /// the sentence that follows. Whole-sentence rewrites are left out: they
    /// are what a group is turned into, not something found in it.
    public func sentenceGroups(for suggestions: [WritingSuggestion], in text: String) -> [SentenceGroup] {
        let length = (text as NSString).length
        let found = suggestions
            .filter {
                $0.kind != .sentence && $0.range.location != NSNotFound
                    && $0.range.location >= 0 && $0.range.length >= 0
                    && $0.range.length <= length && $0.range.location <= length - $0.range.length
            }
            .sorted {
                $0.range.location != $1.range.location
                    ? $0.range.location < $1.range.location
                    : $0.range.length < $1.range.length
            }
        guard !found.isEmpty else { return [] }
        let sentences = fineSentenceRanges(in: text)
        guard !sentences.isEmpty else { return [] }

        var groups: [SentenceGroup] = []
        var index = 0
        var held: [WritingSuggestion] = []
        func close() {
            guard !held.isEmpty else { return }
            var extent = sentences[index]
            for suggestion in held {
                extent = NSUnionRange(extent, suggestion.range)
            }
            groups.append(SentenceGroup(sentence: sentences[index], extent: extent, suggestions: held))
            held = []
        }
        for suggestion in found {
            // Move on to the sentence this one belongs to. Something to add
            // at the very end of a sentence still belongs to that sentence.
            while index < sentences.count - 1 {
                let end = NSMaxRange(sentences[index])
                let inside = suggestion.range.location < end
                    || (suggestion.range.location == end && suggestion.range.length == 0)
                if inside { break }
                close()
                index += 1
            }
            held.append(suggestion)
        }
        close()
        return groups
    }

    /// Where each sentence of `text` sits, for the signs. `sentenceRanges`
    /// does not end a sentence at a full stop when the next word starts with
    /// a small letter, which is how hurried typing goes ("…it today. i want
    /// it now"). Here those are separate sentences too, unless the full stop
    /// belongs to an abbreviation, an initial, a number or a row of dots.
    public func fineSentenceRanges(in text: String) -> [NSRange] {
        let source = text as NSString
        var ranges: [NSRange] = []
        for whole in sentenceRanges(in: text) {
            var start = whole.location
            let end = NSMaxRange(whole)
            var index = whole.location
            while index < end - 2 {
                defer { index += 1 }
                let unit = source.character(at: index)
                guard unit == 46 || unit == 33 || unit == 63 else { continue }
                // The space after it, then the word that follows.
                var next = index + 1
                while next < end, Self.isGap(source.character(at: next)) {
                    next += 1
                }
                guard next > index + 1, next < end,
                      Self.isSmallLetter(source.character(at: next)) else { continue }
                if unit == 46, !Self.endsSentence(source, at: index, from: start) { continue }
                ranges.append(NSRange(location: start, length: index + 1 - start))
                start = next
                index = next - 1
            }
            ranges.append(NSRange(location: start, length: end - start))
        }
        return ranges
    }

    private static func isGap(_ unit: unichar) -> Bool {
        unit == 32 || unit == 9 || unit == 0xA0
    }

    private static func isSmallLetter(_ unit: unichar) -> Bool {
        guard let scalar = Unicode.Scalar(unit) else { return false }
        return scalar.properties.isLowercase && scalar.properties.isAlphabetic
    }

    /// Whether the full stop at `index` ends a sentence, going by the word in front of it.
    private static func endsSentence(_ source: NSString, at index: Int, from start: Int) -> Bool {
        // One of a row of dots trails off rather than stopping.
        if index > start, source.character(at: index - 1) == 46 { return false }
        var first = index
        var dotted = false
        var lettered = false
        while first > start {
            let unit = source.character(at: first - 1)
            if unit == 46 {
                dotted = true
            } else if let scalar = Unicode.Scalar(unit), scalar.properties.isAlphabetic {
                lettered = true
            } else if !(unit >= 48 && unit <= 57), unit != 39, unit != 0x2019 {
                break
            }
            first -= 1
        }
        let word = source.substring(with: NSRange(location: first, length: index - first))
        // Nothing in front of it, or "e.g." and its like.
        if word.isEmpty || dotted { return false }
        // A number: "1." at the head of a list item goes on, "in 2019." stops.
        if !lettered { return first > start }
        // An initial, or a short form that is followed by more of the sentence.
        return word.count > 1 && !abbreviations.contains(word.lowercased())
    }

    /// Short forms that are followed by more of the same sentence.
    private static let abbreviations: Set<String> = [
        "etc", "vs", "viz", "cf", "approx", "incl", "excl", "ca", "mr", "mrs", "ms", "dr", "prof", "st", "mt",
        "dept", "inc", "ltd", "co", "corp", "al", "sr", "jr", "misc", "govt", "esp", "eg", "ie", "fig", "vol",
        "ref", "est", "nos", "tel", "ext", "avg"
    ]

    /// The whole of a group put right in one go: its sentence with every
    /// suggestion that has a replacement applied. Nil when there is nothing
    /// to apply, or applying it all would change nothing.
    public func correction(of group: SentenceGroup, in text: String) -> WritingSuggestion? {
        let source = text as NSString
        guard group.extent.location >= 0, NSMaxRange(group.extent) <= source.length else { return nil }
        let original = source.substring(with: group.extent)
        let corrected = NSMutableString(string: original)
        var applied = 0
        // From the end backwards, so that the places still to come stay put.
        // Anything that overlaps a change already made is left out.
        var floor = Int.max
        let lastFirst = group.fixes.sorted {
            $0.range.location != $1.range.location
                ? $0.range.location > $1.range.location
                : $0.range.length > $1.range.length
        }
        for fix in lastFirst {
            guard NSMaxRange(fix.range) <= floor,
                  fix.range.location >= group.extent.location else { continue }
            let local = NSRange(location: fix.range.location - group.extent.location, length: fix.range.length)
            guard NSMaxRange(local) <= corrected.length else { continue }
            corrected.replaceCharacters(in: local, with: fix.replacement)
            floor = fix.range.location
            applied += 1
        }
        guard applied > 0, corrected as String != original else { return nil }
        return WritingSuggestion(
            range: group.extent,
            title: "The sentence, corrected",
            explanation: applied == 1
                ? "Its one suggestion, applied."
                : "Its \(applied) suggestions, applied together.",
            replacement: corrected as String,
            kind: .sentence
        )
    }
}
