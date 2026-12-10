import AppKit
import Foundation

public struct LocalWritingAnalyser: Sendable {
    public init() {}

    // MARK: - Public API

    /// - Parameter supplementary: Suggestions found elsewhere, such as
    ///   corrections from the on-device model. They are added where they do
    ///   not clash with a wording suggestion of the analyser's own.
    @MainActor
    public func analyse(
        _ text: String,
        tone: WritingTone = .poshPolite,
        ignoredWords: Set<String> = [],
        options: AnalysisOptions = AnalysisOptions(),
        supplementary: [WritingSuggestion] = []
    ) -> WritingAnalysis {
        let rules = keepingLines(ruleSuggestions(in: text, tone: tone, ignoredWords: ignoredWords), in: text)
        let spelling = keepingLines(spellingSuggestions(in: text, ignoredWords: ignoredWords), in: text)
        let grammar = keepingLines(grammarSuggestions(in: text), in: text)
        let builtIn = resolveOverlaps(rules + spelling + grammar)
        let resolved = supplementary.isEmpty
            ? builtIn
            : merging(keepingLines(supplementary, in: text), into: builtIn, length: text.utf16.count)
        let phraseLevel = options.disabledCategories.isEmpty
            ? resolved
            : resolved.filter { !options.disabledCategories.contains($0.category) }
        let sentences = options.includeSentenceRewrites
            ? sentenceSuggestions(in: text, applying: phraseLevel, tone: tone)
            : []
        let measured = self.metrics(for: text)
        // Tone is judged on everything found, even groups the reader has hidden.
        let tone = detectTone(in: text, suggestions: resolved)
        let rewritten = applying(resolveOverlaps(rules).filter { !$0.isAdvisory }, to: text)

        return WritingAnalysis(
            suggestions: phraseLevel + sentences,
            rewrittenText: rewritten,
            metrics: measured,
            score: score(for: phraseLevel, metrics: measured),
            tone: tone
        )
    }

    public func rewrite(_ text: String, tone: WritingTone = .poshPolite) -> String {
        let suggestions = resolveOverlaps(
            keepingLines(ruleSuggestions(in: text, tone: tone, ignoredWords: []), in: text)
        ).filter { !$0.isAdvisory }
        return applying(suggestions, to: text)
    }

    /// Everything the analyser can put right by itself, applied in one go:
    /// wording, British spelling, misspellings and slips of grammar.
    @MainActor
    public func polish(
        _ text: String,
        tone: WritingTone = .poshPolite,
        ignoredWords: Set<String> = []
    ) -> String {
        let fixes = resolveOverlaps(
            keepingLines(
                ruleSuggestions(in: text, tone: tone, ignoredWords: ignoredWords)
                    + spellingSuggestions(in: text, ignoredWords: ignoredWords)
                    + grammarSuggestions(in: text),
                in: text
            )
        ).filter { !$0.isAdvisory }
        return applying(fixes, to: text)
    }

    /// The layout of a text is the writer's own. A suggestion that would
    /// take away a line break, or add one, is left out: nothing offered may
    /// run two lines or two paragraphs together.
    private func keepingLines(_ suggestions: [WritingSuggestion], in text: String) -> [WritingSuggestion] {
        let source = text as NSString
        func lineBreaks(in words: NSString) -> Int {
            var count = 0
            for index in 0..<words.length where Self.isLineBreak(words.character(at: index)) {
                count += 1
            }
            return count
        }
        return suggestions.filter { suggestion in
            guard suggestion.range.location != NSNotFound,
                  suggestion.range.location >= 0,
                  NSMaxRange(suggestion.range) <= source.length else { return true }
            return lineBreaks(in: source.substring(with: suggestion.range) as NSString)
                == lineBreaks(in: suggestion.replacement as NSString)
        }
    }

    private static func isLineBreak(_ unit: unichar) -> Bool {
        unit == 10 || unit == 13 || unit == 0x0B || unit == 0x0C || unit == 0x85 || unit == 0x2028 || unit == 0x2029
    }

    public func transform(_ text: String, mode: WritingMode) -> String {
        switch mode {
        case .improve:
            rewrite(text, tone: .poshPolite)
        case .rephrase:
            rephrase(text)
        case .shorten:
            shorten(text)
        case .friendly:
            rewrite(text, tone: .friendly)
        case .formal:
            rewrite(text, tone: .formal)
        }
    }

    public func metrics(for text: String) -> WritingMetrics {
        let words = tokenCount(in: text, unit: .word)
        let sentences = max(1, tokenCount(in: text, unit: .sentence))
        let average = words == 0 ? 0 : Double(words) / Double(sentences)
        let lengthPenalty = min(35, Int(max(0, average - 12) * 2))
        let passivePenalty = passivePhrases(in: text).count * 3

        var readability = 100
        if words > 0 {
            let syllables = Double(syllableCount(in: text))
            let ease = 206.835 - 1.015 * average - 84.6 * (syllables / Double(words))
            readability = max(0, min(100, Int(ease.rounded())))
        }

        return WritingMetrics(
            wordCount: words,
            sentenceCount: text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0 : sentences,
            averageWordsPerSentence: average,
            readingMinutes: max(0, Int(ceil(Double(words) / 200))),
            clarityScore: text.isEmpty ? 100 : max(0, 100 - lengthPenalty - passivePenalty),
            readability: readability,
            speakingMinutes: max(0, Int(ceil(Double(words) / 130)))
        )
    }

    /// A quick estimate: one syllable for each run of vowels, less a silent final "e".
    private func syllableCount(in text: String) -> Int {
        var total = 0
        var inWord = false
        var previousWasVowel = false
        var wordSyllables = 0
        var lastLetter: UInt8 = 0
        func closeWord() {
            guard inWord else { return }
            if lastLetter == 101, wordSyllables > 1 {
                wordSyllables -= 1
            }
            total += max(1, wordSyllables)
            inWord = false
            previousWasVowel = false
            wordSyllables = 0
        }
        for unit in text.utf8 {
            let lower = unit | 0x20
            guard lower >= 97, lower <= 122, unit < 128 else {
                closeWord()
                continue
            }
            inWord = true
            let isVowel = lower == 97 || lower == 101 || lower == 105 || lower == 111 || lower == 117 || lower == 121
            if isVowel, !previousWasVowel {
                wordSyllables += 1
            }
            previousWasVowel = isVowel
            lastLetter = lower
        }
        closeWord()
        return total
    }

    // MARK: - Rule engine

    /// Every rule-based suggestion, with ranges that refer to the original text.
    private func ruleSuggestions(
        in text: String,
        tone: WritingTone,
        ignoredWords: Set<String>
    ) -> [WritingSuggestion] {
        guard !text.isEmpty else { return [] }
        var suggestions: [WritingSuggestion] = []
        suggestions += phraseSuggestions(in: text, rules: Self.courtesyRules(for: tone), tone: tone)
        if tone == .poshPolite {
            suggestions += phraseSuggestions(in: text, rules: Self.vocabularyPhrases, tone: tone)
        }
        suggestions += phraseSuggestions(in: text, rules: Self.wordyPhrases, tone: tone)
        suggestions += phraseSuggestions(in: text, rules: Self.stockPhrases, tone: tone)
        suggestions += phraseSuggestions(in: text, rules: Self.commonErrors, tone: tone)
        suggestions += wordSuggestions(in: text, tone: tone, ignoredWords: ignoredWords)
        suggestions += tenseSuggestions(in: text)
        suggestions += mechanicalSuggestions(in: text)
        suggestions += passiveSuggestions(in: text)
        return suggestions
    }

    private func phraseSuggestions(
        in text: String,
        rules: [PhraseRule],
        tone: WritingTone
    ) -> [WritingSuggestion] {
        let lower = text.lowercased()
        let source = text as NSString
        let whole = NSRange(location: 0, length: source.length)
        var suggestions: [WritingSuggestion] = []

        for rule in rules {
            guard lower.contains(rule.probe),
                  let regex = RegexCache.shared.regex(
                      rule.pattern,
                      options: [.caseInsensitive, .anchorsMatchLines]
                  ) else {
                continue
            }
            for match in regex.matches(in: text, range: whole) {
                let range = match.range(at: 1)
                guard range.location != NSNotFound, range.length > 0 else { continue }
                let before = wordBefore(range.location, in: source)
                if rule.guarded, Self.clauseGuards.contains(before) { continue }
                if rule.notAfter.contains(before) { continue }
                let original = source.substring(with: range)
                let replacement = cased(
                    rule.replacement,
                    like: original,
                    sentenceStart: isSentenceStart(range.location, in: source),
                    mirrorAllCaps: false
                )
                guard replacement != original else { continue }
                suggestions.append(
                    WritingSuggestion(
                        range: range,
                        title: rule.kind == .politeness ? "\(tone.displayName) wording" : rule.title,
                        explanation: rule.explanation,
                        replacement: replacement,
                        kind: rule.kind
                    )
                )
            }
        }
        return suggestions
    }

    private func wordSuggestions(
        in text: String,
        tone: WritingTone,
        ignoredWords: Set<String>
    ) -> [WritingSuggestion] {
        guard let regex = RegexCache.shared.regex("[A-Za-z]+") else { return [] }
        let source = text as NSString
        var suggestions: [WritingSuggestion] = []

        for match in regex.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            let word = source.substring(with: match.range)
            let key = word.lowercased()
            guard !ignoredWords.contains(key) else { continue }
            let start = isSentenceStart(match.range.location, in: source)

            if let british = Self.britishSpellings[key] {
                suggestions.append(
                    WritingSuggestion(
                        range: match.range,
                        title: "British spelling",
                        explanation: "Uses the preferred British English spelling.",
                        replacement: cased(british, like: word, sentenceStart: start, mirrorAllCaps: true),
                        kind: .britishEnglish
                    )
                )
            } else if tone == .poshPolite, let posh = Self.britishVocabulary[key] {
                suggestions.append(
                    WritingSuggestion(
                        range: match.range,
                        title: "Posh vocabulary",
                        explanation: "A more polished British word for “\(key)”.",
                        replacement: cased(posh, like: word, sentenceStart: start, mirrorAllCaps: true),
                        kind: .vocabulary
                    )
                )
            }
        }
        return suggestions
    }

    private func mechanicalSuggestions(in text: String) -> [WritingSuggestion] {
        let source = text as NSString
        let whole = NSRange(location: 0, length: source.length)
        var suggestions: [WritingSuggestion] = []

        // Repeated words: "the the", or a longer run of the same word, as one suggestion.
        if let regex = RegexCache.shared.regex(
            "\\b([A-Za-z]+)(?:[ \\t\\u00A0]+\\1\\b)+",
            options: [.caseInsensitive]
        ) {
            for match in regex.matches(in: text, range: whole) {
                let first = source.substring(with: match.range(at: 1))
                guard !Self.allowedRepeats.contains(first.lowercased()) else { continue }
                suggestions.append(
                    WritingSuggestion(
                        range: match.range,
                        title: "Repeated word",
                        explanation: "The same word is repeated here.",
                        replacement: first,
                        kind: .punctuation
                    )
                )
            }
        }

        // Two or more spaces between words.
        if let regex = RegexCache.shared.regex("(?<=\\S) {2,}(?=\\S)") {
            for match in regex.matches(in: text, range: whole) {
                suggestions.append(
                    WritingSuggestion(
                        range: match.range,
                        title: "Extra space",
                        explanation: "One space is quite sufficient here.",
                        replacement: " ",
                        kind: .punctuation
                    )
                )
            }
        }

        // A space before punctuation: "hello ,".
        if let regex = RegexCache.shared.regex(
            "([A-Za-z0-9]) +([,;:.!?])(?=\\s|$)",
            options: [.anchorsMatchLines]
        ) {
            for match in regex.matches(in: text, range: whole) {
                let letter = source.substring(with: match.range(at: 1))
                let mark = source.substring(with: match.range(at: 2))
                suggestions.append(
                    WritingSuggestion(
                        range: match.range,
                        title: "Space before punctuation",
                        explanation: "Punctuation sits directly after the word.",
                        replacement: letter + mark,
                        kind: .punctuation
                    )
                )
            }
        }

        // A lowercase "i" used as a pronoun.
        if let regex = RegexCache.shared.regex(
            "(?<![A-Za-z'’.])i(?!\\.e\\.)(?=['’\\s,.!?;:]|$)",
            options: [.anchorsMatchLines]
        ) {
            for match in regex.matches(in: text, range: whole) {
                suggestions.append(
                    WritingSuggestion(
                        range: match.range,
                        title: "Capitalise “I”",
                        explanation: "The pronoun “I” is always a capital letter.",
                        replacement: "I",
                        kind: .punctuation
                    )
                )
            }
        }

        // A sentence that begins with a lowercase letter.
        if let regex = RegexCache.shared.regex(
            "(?:^|[.!?]\\s+)([a-z])(?![A-Z])",
            options: [.anchorsMatchLines]
        ) {
            for match in regex.matches(in: text, range: whole) {
                let range = match.range(at: 1)
                guard range.location != NSNotFound else { continue }
                let lead = source.substring(
                    with: NSRange(location: max(0, range.location - 9), length: min(9, range.location))
                ).lowercased().trimmingCharacters(in: .whitespaces)
                if Self.abbreviations.contains(where: { lead.hasSuffix($0) }) { continue }
                if looksLikeAddress(at: range.location, in: source) { continue }
                let letter = source.substring(with: range)
                suggestions.append(
                    WritingSuggestion(
                        range: range,
                        title: "Start with a capital letter",
                        explanation: "Sentences conventionally begin with a capital letter.",
                        replacement: letter.uppercased(),
                        kind: .punctuation
                    )
                )
            }
        }

        return suggestions
    }

    private func passiveSuggestions(in text: String) -> [WritingSuggestion] {
        var suggestions: [WritingSuggestion] = []
        for phrase in passivePhrases(in: text) {
            guard let range = text.range(of: phrase, options: .caseInsensitive) else { continue }
            suggestions.append(
                WritingSuggestion(
                    range: NSRange(range, in: text),
                    title: "Consider active wording",
                    explanation: "Active phrasing is often clearer and more direct.",
                    replacement: String(text[range]),
                    kind: .clarity,
                    isAdvisory: true
                )
            )
        }
        return suggestions
    }

    /// Keeps the earliest, longest suggestion wherever two would touch the same words.
    private func resolveOverlaps(_ suggestions: [WritingSuggestion]) -> [WritingSuggestion] {
        let ordered = suggestions.enumerated().sorted { left, right in
            let a = left.element.range
            let b = right.element.range
            if a.location != b.location { return a.location < b.location }
            if a.length != b.length { return a.length > b.length }
            return left.offset < right.offset
        }
        var kept: [WritingSuggestion] = []
        var end = 0
        for (_, suggestion) in ordered {
            guard suggestion.range.location != NSNotFound,
                  suggestion.range.location >= end else { continue }
            kept.append(suggestion)
            end = NSMaxRange(suggestion.range)
        }
        return kept
    }

    private func applying(_ suggestions: [WritingSuggestion], to text: String) -> String {
        let result = NSMutableString(string: text)
        for suggestion in suggestions.sorted(by: { $0.range.location > $1.range.location }) {
            guard NSMaxRange(suggestion.range) <= result.length else { continue }
            result.replaceCharacters(in: suggestion.range, with: suggestion.replacement)
        }
        return result as String
    }

    // MARK: - Tense

    /// Puts right the tense of a present perfect that stands beside a
    /// finished time, and nothing else. For wording that has come from
    /// elsewhere, such as a correction suggested by a language model.
    public func correctingTense(_ text: String) -> String {
        applying(resolveOverlaps(tenseSuggestions(in: text)), to: text)
    }

    /// The present perfect beside a finished time: "I have seen him
    /// yesterday" wants the simple past, "I saw him yesterday". The rule
    /// keeps to the plain cases. Wherever another clause may lie between the
    /// verb and the time it holds back, so that "I have read the book you
    /// gave me yesterday" is left alone.
    private func tenseSuggestions(in text: String) -> [WritingSuggestion] {
        let source = text as NSString
        let whole = NSRange(location: 0, length: source.length)
        // Nothing to do without a finished time somewhere in the text.
        guard let hint = RegexCache.shared.regex("\\b(?:yesterday|ago|last)\\b", options: [.caseInsensitive]),
              hint.firstMatch(in: text, range: whole) != nil else { return [] }
        var suggestions: [WritingSuggestion] = []

        // The verb first: "have seen him yesterday".
        if let regex = RegexCache.shared.regex(Self.verbThenTime, options: [.caseInsensitive]) {
            for match in regex.matches(in: text, range: whole) {
                let between = source.substring(with: match.range(at: 6))
                let time = source.substring(with: match.range(at: 7))
                guard Self.isOneClause(between, before: time),
                      let suggestion = tenseSuggestion(for: match, firstGroup: 1, in: source) else { continue }
                suggestions.append(suggestion)
            }
        }
        // The time first, at the head of a sentence: "Yesterday I have seen him".
        if let regex = RegexCache.shared.regex(Self.timeThenVerb, options: [.caseInsensitive]) {
            for match in regex.matches(in: text, range: whole) {
                guard isSentenceStart(match.range.location, in: source),
                      Self.isPlainSubject(source.substring(with: match.range(at: 1))),
                      let suggestion = tenseSuggestion(for: match, firstGroup: 2, in: source) else { continue }
                suggestions.append(suggestion)
            }
        }
        return suggestions
    }

    /// The simple past for one "have seen", "I've seen" or "has been sent".
    /// The five groups from `firstGroup` are: a pronoun and its "'ve", or
    /// "have" or "has"; then "been", if there; then the verb.
    private func tenseSuggestion(
        for match: NSTextCheckingResult,
        firstGroup: Int,
        in source: NSString
    ) -> WritingSuggestion? {
        let pronoun = match.range(at: firstGroup)
        let auxiliary = match.range(at: firstGroup + 2)
        let been = match.range(at: firstGroup + 3)
        let verb = match.range(at: firstGroup + 4)
        guard verb.location != NSNotFound else { return nil }
        let word = source.substring(with: verb)
        let start: Int
        var lead = ""
        let singular: Bool
        if pronoun.location != NSNotFound {
            let typed = source.substring(with: pronoun)
            start = pronoun.location
            lead = typed + " "
            singular = typed.lowercased() == "i"
        } else if auxiliary.location != NSNotFound {
            start = auxiliary.location
            // "should have gone yesterday" is another matter altogether.
            let before = wordBefore(auxiliary.location, in: source)
            guard !Self.wordsBeforeHave.contains(before),
                  !["n't", "n’t", "'d", "’d", "'ll", "’ll"].contains(where: before.hasSuffix) else { return nil }
            singular = before == "i" || source.substring(with: auxiliary).lowercased() == "has"
        } else {
            return nil
        }
        let lowered = word.lowercased()
        var replacement: String
        if been.location != NSNotFound {
            // "has been sent yesterday" becomes "was sent yesterday".
            guard Self.pastForms[lowered] != nil || Self.endsLikePast(lowered) else { return nil }
            replacement = lead + (singular ? "was" : "were") + " " + word
        } else {
            guard let past = Self.simplePast(of: lowered) else { return nil }
            replacement = lead + past
        }
        let range = NSRange(location: start, length: NSMaxRange(verb) - start)
        let original = source.substring(with: range)
        if lead.isEmpty, original.first?.isUppercase == true {
            replacement = replacement.prefix(1).uppercased() + replacement.dropFirst()
        }
        guard original != replacement else { return nil }
        return WritingSuggestion(
            range: range,
            title: "Verb tense",
            explanation: "With a finished time such as “yesterday” or “last week”, the simple past is wanted: “I went”, not “I have gone”.",
            replacement: replacement,
            kind: .punctuation
        )
    }

    // MARK: - Score and tone

    private func score(for suggestions: [WritingSuggestion], metrics: WritingMetrics) -> WritingScore {
        let words = Double(max(metrics.wordCount, 20))
        func value(_ category: WritingSuggestion.Category, weight: Double) -> Int {
            let issues = Double(suggestions.filter { $0.category == category }.count)
            let raw = 100 - issues / words * 100 * weight
            return max(0, min(100, Int(raw.rounded())))
        }
        let correctness = value(.correctness, weight: 4)
        let clarity = min(metrics.clarityScore, value(.clarity, weight: 4))
        let poshness = value(.poshness, weight: 2.5)
        let courtesy = value(.courtesy, weight: 4)
        let blended = Double(correctness) * 0.35 + Double(clarity) * 0.25
            + Double(courtesy) * 0.25 + Double(poshness) * 0.15
        return WritingScore(
            overall: Int(blended.rounded()),
            correctness: correctness,
            clarity: clarity,
            poshness: poshness,
            courtesy: courtesy
        )
    }

    private func detectTone(in text: String, suggestions: [WritingSuggestion]) -> DetectedTone {
        let lower = text.lowercased()
        let words = lower.split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "’" })
        guard words.count >= 3 else { return .neutral }

        func hits(_ markers: [String]) -> Int {
            markers.filter { lower.contains($0) }.count
        }
        let polite = hits(Self.politeMarkers)
        let posh = hits(Self.poshMarkers)
        let friendly = hits(Self.friendlyMarkers)
        var shouting = 0
        for word in text.split(whereSeparator: { $0 == " " || $0 == "\n" }) where word.count > 3 {
            let letters = word.filter(\.isLetter)
            if letters.count > 3, letters.allSatisfy(\.isUppercase) {
                shouting += 1
            }
        }
        let blunt = suggestions.filter { $0.kind == .politeness }.count
            + shouting
            + (text.contains("!!") ? 1 : 0)

        if blunt >= 2, polite == 0 { return .curt }
        if blunt >= 1, polite == 0 { return .direct }
        if posh >= 2, polite >= 1 { return .posh }
        if polite >= 1 { return .courteous }
        if friendly >= 1 { return .friendly }
        return .neutral
    }

    // MARK: - Apple spelling and grammar

    @MainActor
    private func spellingSuggestions(in text: String, ignoredWords: Set<String>) -> [WritingSuggestion] {
        let checker = NSSpellChecker.shared
        checker.automaticallyIdentifiesLanguages = true
        var offset = 0
        var suggestions: [WritingSuggestion] = []
        var misses = 0

        while offset < text.utf16.count, misses < 40 {
            let range = checker.checkSpelling(
                of: text,
                startingAt: offset,
                language: "en_GB",
                wrap: false,
                inSpellDocumentWithTag: 0,
                wordCount: nil
            )
            guard range.location != NSNotFound else { break }
            if range.location < offset { break }
            guard let candidateRange = Range(range, in: text) else { break }
            let word = String(text[candidateRange])
            offset = NSMaxRange(range)
            misses += 1
            if ignoredWords.contains(word.lowercased()) { continue }

            // Ask for the full list of guesses only when there is no single correction.
            let correction = checker.correction(
                forWordRange: range,
                in: text,
                language: "en_GB",
                inSpellDocumentWithTag: 0
            ) ?? checker.guesses(
                forWordRange: range,
                in: text,
                language: "en_GB",
                inSpellDocumentWithTag: 0
            )?.first
            if let first = correction {
                suggestions.append(
                    WritingSuggestion(
                        range: range,
                        title: "Spelling: “\(word)”",
                        explanation: "The British English dictionary suggests this spelling.",
                        replacement: first,
                        kind: .spelling
                    )
                )
            }
        }

        return suggestions
    }

    /// Where each sentence of `text` sits, without the spaces around it.
    public func sentenceRanges(in text: String) -> [NSRange] {
        let source = text as NSString
        var ranges: [NSRange] = []
        let tagger = NSLinguisticTagger(tagSchemes: [.tokenType], options: 0)
        tagger.string = text
        tagger.enumerateTags(
            in: NSRange(location: 0, length: source.length),
            unit: .sentence,
            scheme: .tokenType,
            options: []
        ) { _, range, _ in
            // A sentence stops at the end of its line. Whatever is done to a
            // sentence can then never run two lines together.
            var lineStart = range.location
            let limit = NSMaxRange(range)
            while lineStart < limit {
                var lineEnd = lineStart
                while lineEnd < limit, !Self.isLineBreak(source.character(at: lineEnd)) {
                    lineEnd += 1
                }
                var start = lineStart
                var end = lineEnd
                while start < end, Self.isSpace(source.character(at: start)) {
                    start += 1
                }
                while end > start, Self.isSpace(source.character(at: end - 1)) {
                    end -= 1
                }
                if end > start {
                    ranges.append(NSRange(location: start, length: end - start))
                }
                lineStart = lineEnd + 1
            }
        }
        return ranges
    }

    private static func isSpace(_ unit: unichar) -> Bool {
        unit == 32 || unit == 9 || unit == 10 || unit == 13 || unit == 0xA0
    }

    /// One suggestion for each sentence with several things to put right:
    /// the sentence with all of them applied, to accept in a single click.
    private func sentenceSuggestions(
        in text: String,
        applying fixes: [WritingSuggestion],
        tone: WritingTone
    ) -> [WritingSuggestion] {
        let usable = fixes.filter { !$0.isAdvisory && $0.range.location != NSNotFound }
        guard usable.count >= 2 else { return [] }
        let source = text as NSString
        var suggestions: [WritingSuggestion] = []
        for range in sentenceRanges(in: text) {
            let inside = usable.filter {
                $0.range.location >= range.location && NSMaxRange($0.range) <= NSMaxRange(range)
            }
            guard inside.count >= 2 else { continue }
            let polished = NSMutableString(string: source.substring(with: range))
            for fix in inside.sorted(by: { $0.range.location > $1.range.location }) {
                let local = NSRange(location: fix.range.location - range.location, length: fix.range.length)
                guard NSMaxRange(local) <= polished.length else { continue }
                polished.replaceCharacters(in: local, with: fix.replacement)
            }
            suggestions.append(
                WritingSuggestion(
                    range: range,
                    title: "Polish this sentence · \(tone.displayName)",
                    explanation: "The whole sentence, with every suggestion applied.",
                    replacement: polished as String,
                    kind: .sentence
                )
            )
        }
        return suggestions
    }

    /// Adds suggestions from outside the analyser. A wider correction that
    /// takes in smaller corrections replaces them; one that would cut across
    /// a wording suggestion is left out.
    private func merging(
        _ extra: [WritingSuggestion],
        into builtIn: [WritingSuggestion],
        length: Int
    ) -> [WritingSuggestion] {
        var kept = builtIn
        for candidate in extra {
            guard candidate.range.location != NSNotFound,
                  candidate.range.length > 0,
                  NSMaxRange(candidate.range) <= length else { continue }
            let touching = kept.filter { NSIntersectionRange($0.range, candidate.range).length > 0 }
            if touching.isEmpty {
                kept.append(candidate)
                continue
            }
            // The analyser already says the same thing, with its own explanation.
            if touching.contains(where: { $0.range == candidate.range && $0.replacement == candidate.replacement }) {
                continue
            }
            let absorbs = touching.allSatisfy {
                $0.category == .correctness
                    && $0.range.location >= candidate.range.location
                    && NSMaxRange($0.range) <= NSMaxRange(candidate.range)
            }
            if absorbs {
                let replaced = Set(touching.map(\.id))
                kept.removeAll { replaced.contains($0.id) }
                kept.append(candidate)
            }
        }
        return resolveOverlaps(kept)
    }

    @MainActor
    private func grammarSuggestions(in text: String) -> [WritingSuggestion] {
        let checker = NSSpellChecker.shared
        checker.automaticallyIdentifiesLanguages = true
        var offset = 0
        var suggestions: [WritingSuggestion] = []
        var checks = 0
        let total = text.utf16.count

        while offset < total, checks < 24 {
            var details: NSArray?
            let sentenceRange = checker.checkGrammar(
                of: text,
                startingAt: offset,
                language: "en_GB",
                wrap: false,
                inSpellDocumentWithTag: 0,
                details: &details
            )
            guard sentenceRange.location != NSNotFound else { break }

            if let issueDetails = details as? [[String: Any]] {
                for detail in issueDetails {
                    let relativeRange = (detail[NSGrammarRange] as? NSValue)?.rangeValue
                        ?? NSRange(location: 0, length: sentenceRange.length)
                    let location = sentenceRange.location + relativeRange.location
                    let length = min(relativeRange.length, total - location)
                    guard location >= 0, length > 0 else { continue }
                    let issueRange = NSRange(location: location, length: length)
                    let message = detail[NSGrammarUserDescription] as? String
                        ?? "Apple's grammar checker found a possible issue."
                    guard Range(issueRange, in: text) != nil,
                          let corrections = detail[NSGrammarCorrections] as? [String],
                          let first = corrections.first,
                          !first.isEmpty else { continue }
                    suggestions.append(
                        WritingSuggestion(
                            range: issueRange,
                            title: "Grammar",
                            explanation: message,
                            replacement: first,
                            kind: .punctuation
                        )
                    )
                }
            }

            let next = NSMaxRange(sentenceRange)
            if next <= offset { break }
            offset = next
            checks += 1
        }

        return suggestions
    }

    // MARK: - Helpers

    private func tokenCount(in text: String, unit: NSLinguisticTaggerUnit) -> Int {
        let tagger = NSLinguisticTagger(tagSchemes: [.tokenType], options: 0)
        tagger.string = text
        var count = 0
        tagger.enumerateTags(
            in: NSRange(text.startIndex..., in: text),
            unit: unit,
            scheme: .tokenType,
            options: [.omitWhitespace, .omitPunctuation]
        ) { _, _, _ in
            count += 1
        }
        return count
    }

    private func passivePhrases(in text: String) -> [String] {
        let markers = ["was done", "was sent", "were given", "is being", "has been", "was made", "were made", "was decided"]
        return markers.filter { text.range(of: $0, options: .caseInsensitive) != nil }
    }

    /// True when the word starting at `location` is a link, an e-mail address,
    /// a file name or an identifier, which should keep its lowercase first letter.
    private func looksLikeAddress(at location: Int, in source: NSString) -> Bool {
        var end = location
        while end < source.length {
            let unit = source.character(at: end)
            if unit == 32 || unit == 9 || unit == 10 || unit == 13 { break }
            end += 1
        }
        var token = source.substring(with: NSRange(location: location, length: end - location))
        while let last = token.last, ".,;:!?".contains(last) {
            token.removeLast()
        }
        return token.contains(where: { ":/@_.#\\".contains($0) || $0.isNumber })
    }

    private func isLetter(_ unit: unichar) -> Bool {
        (unit >= 65 && unit <= 90) || (unit >= 97 && unit <= 122) || unit == 39 || unit == 0x2019
    }

    /// The word immediately before `location` on the same line, lowercased.
    private func wordBefore(_ location: Int, in source: NSString) -> String {
        var end = location
        while end > 0, source.character(at: end - 1) == 32 || source.character(at: end - 1) == 9 {
            end -= 1
        }
        var start = end
        while start > 0, isLetter(source.character(at: start - 1)) {
            start -= 1
        }
        guard end > start else { return "" }
        return source.substring(with: NSRange(location: start, length: end - start)).lowercased()
    }

    private func isSentenceStart(_ location: Int, in source: NSString) -> Bool {
        var index = location
        while index > 0 {
            let unit = source.character(at: index - 1)
            if unit == 10 || unit == 13 { return true }
            if unit == 32 || unit == 9 {
                index -= 1
                continue
            }
            return unit == 46 || unit == 33 || unit == 63
        }
        return true
    }

    private func cased(
        _ replacement: String,
        like original: String,
        sentenceStart: Bool,
        mirrorAllCaps: Bool
    ) -> String {
        if replacement == "I" || replacement.hasPrefix("I ")
            || replacement.hasPrefix("I'") || replacement.hasPrefix("I’") {
            return replacement
        }
        if mirrorAllCaps, original.count > 3, original == original.uppercased() {
            return replacement.uppercased()
        }
        let capital = sentenceStart || (original.first?.isUppercase ?? false)
        return capital
            ? replacement.prefix(1).uppercased() + replacement.dropFirst()
            : replacement.prefix(1).lowercased() + replacement.dropFirst()
    }

    private func rephrase(_ text: String) -> String {
        var result = rewrite(text, tone: .poshPolite)
        let alternatives: [(String, String)] = [
            ("\\bWould you be so kind as to\\b", "Could you please"),
            ("\\bI would be grateful for\\b", "I would appreciate"),
            ("\\bI should be grateful if I could have\\b", "May I please request"),
            ("\\bI should like to\\b", "I would very much like to"),
            ("\\bThank you very much\\b", "Many thanks"),
            ("\\bCertainly\\b", "Of course"),
            ("\\bI am afraid not\\b", "Unfortunately, not at this time"),
            ("\\bI do apologise\\b", "Please accept my apologies"),
            ("\\bat your earliest convenience\\b", "whenever you have a moment")
        ]
        for (pattern, replacement) in alternatives {
            if let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
                result = expression.stringByReplacingMatches(
                    in: result,
                    range: NSRange(result.startIndex..., in: result),
                    withTemplate: replacement
                )
            }
        }
        return result
    }

    private func shorten(_ text: String) -> String {
        let polite = rewrite(text, tone: .poshPolite)
        // Line by line. The words of a line are shortened; its indentation,
        // the spaces after it and its line break stay exactly as they are,
        // so nothing is ever run together. A line with nothing to take out
        // is not touched at all.
        var result = ""
        var start = polite.startIndex
        while start < polite.endIndex {
            let rest = polite[start...]
            let breakAt = rest.firstIndex(where: { $0.isNewline })
            let line = breakAt.map { rest[..<$0] } ?? rest
            let indent = String(line.prefix(while: { $0.isWhitespace }))
            let remainder = line.dropFirst(indent.count)
            let after = String(remainder.reversed().prefix(while: { $0.isWhitespace }).reversed())
            let words = String(remainder.dropLast(after.count))
            var shorter = words
            for pattern in Self.omissions {
                guard let expression = RegexCache.shared.regex(pattern, options: [.caseInsensitive]) else { continue }
                shorter = expression.stringByReplacingMatches(
                    in: shorter,
                    range: NSRange(shorter.startIndex..., in: shorter),
                    withTemplate: " "
                )
            }
            if shorter != words {
                // Taking a word out leaves a gap where it was.
                shorter = shorter
                    .replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespaces)
            }
            result += indent + shorter + after
            if let breakAt {
                result.append(polite[breakAt])
                start = polite.index(after: breakAt)
            } else {
                start = polite.endIndex
            }
        }
        return result
    }

    /// Words that add length and little else. "Very" stays where taking it
    /// out would leave no English behind: "thank you very much", "very well".
    private static let omissions = [
        "\\bjust\\b(?!\\s+(?:now|about)\\b)", "\\breally\\b", "\\bvery\\b(?!\\s+(?:much|well|best|least|same)\\b)",
        "\\bactually\\b", "\\bbasically\\b",
        "\\bI think that\\b", "\\bin order to\\b", "\\bat this point in time\\b"
    ]
}

// MARK: - Rules

/// Compiled patterns are kept for the life of the app, so each rule is compiled once.
private final class RegexCache: @unchecked Sendable {
    static let shared = RegexCache()

    private var storage: [String: NSRegularExpression] = [:]
    private let lock = NSLock()

    func regex(
        _ pattern: String,
        options: NSRegularExpression.Options = []
    ) -> NSRegularExpression? {
        let key = "\(options.rawValue)|\(pattern)"
        lock.lock()
        defer { lock.unlock() }
        if let cached = storage[key] {
            return cached
        }
        guard let created = try? NSRegularExpression(pattern: pattern, options: options) else {
            return nil
        }
        storage[key] = created
        return created
    }
}

private struct PhraseRule: Sendable {
    enum Position: Sendable {
        case anywhere
        case sentenceStart
        case standaloneReply
    }

    let key: String
    let replacement: String
    let explanation: String
    let kind: WritingSuggestion.Kind
    let title: String
    let position: Position
    let guarded: Bool
    let notAfter: [String]
    let probe: String
    let pattern: String

    init(
        _ key: String,
        _ replacement: String,
        _ explanation: String,
        kind: WritingSuggestion.Kind,
        title: String,
        position: Position = .anywhere,
        guarded: Bool = false,
        notAfter: [String] = []
    ) {
        self.key = key
        self.replacement = replacement
        self.explanation = explanation
        self.kind = kind
        self.title = title
        self.position = position
        self.guarded = guarded
        self.notAfter = notAfter

        let parts = key.split(separator: " ").map(String.init)
        let plain = parts.filter { !$0.contains("'") }
        if let longest = plain.max(by: { $0.count < $1.count }) {
            probe = longest
        } else {
            probe = String(key.prefix(while: { $0 != "'" }))
        }

        let body = parts
            .map { NSRegularExpression.escapedPattern(for: $0).replacingOccurrences(of: "'", with: "['’]") }
            .joined(separator: "\\s+")
        switch position {
        case .anywhere:
            pattern = "(?<![A-Za-z'’])(\(body))(?![A-Za-z'’])"
        case .sentenceStart:
            pattern = "(?:^|[.!?]\\s+)(\(body))(?![A-Za-z'’])"
        case .standaloneReply:
            pattern = "(?:^|[.!?]\\s+)(\(body))(?=\\s*[,.!?;:]|\\s*$)"
        }
    }

    static func courtesy(
        _ key: String,
        _ replacement: String,
        _ explanation: String,
        position: Position = .anywhere,
        guarded: Bool = false,
        notAfter: [String] = []
    ) -> PhraseRule {
        PhraseRule(
            key, replacement, explanation,
            kind: .politeness, title: "More courteous wording",
            position: position, guarded: guarded, notAfter: notAfter
        )
    }

    static func vocab(
        _ key: String,
        _ replacement: String,
        _ explanation: String = "A more polished British expression."
    ) -> PhraseRule {
        PhraseRule(key, replacement, explanation, kind: .vocabulary, title: "Posh vocabulary")
    }

    static func wordy(_ key: String, _ replacement: String) -> PhraseRule {
        PhraseRule(
            key, replacement, "Says the same thing in fewer words.",
            kind: .clarity, title: "Tighter wording"
        )
    }

    static func stock(_ key: String, _ replacement: String) -> PhraseRule {
        PhraseRule(
            key, replacement,
            "A stock phrase that can read as machine-written. Plainer wording sounds more like you.",
            kind: .clarity, title: "Stock phrase"
        )
    }

    static func error(_ key: String, _ replacement: String, _ explanation: String) -> PhraseRule {
        PhraseRule(key, replacement, explanation, kind: .punctuation, title: "Grammar")
    }
}

extension LocalWritingAnalyser {
    /// Words that, when they come directly before a phrase, mean it is part of a
    /// larger clause ("what I want is…") and should be left alone.
    fileprivate static let clauseGuards: Set<String> = [
        "how", "what", "where", "when", "why", "who", "if", "that", "whether",
        "do", "does", "did", "than", "as", "everything", "all", "whatever", "because"
    ]

    // MARK: Tense

    private static let finishedTime = "the[ \\t]+day[ \\t]+before[ \\t]+yesterday|yesterday"
        + "|last[ \\t]+(?:night|week|month|year|weekend|evening|monday|tuesday|wednesday|thursday|friday|saturday|sunday)"

    /// "I've" or "have"/"has", then "been" if there, then the verb: five groups.
    private static let perfectVerb = "(?:\\b(I|you|we|they)(['’]ve)|\\b(have|has))[ \\t]+(been[ \\t]+)?([a-z]+)\\b"

    /// A present perfect, up to six words on the same line, then a finished time.
    fileprivate static let verbThenTime = perfectVerb
        + "((?:[ \\t]+[\\w'’£$€%\\-]+(?:\\.\\d+)?){0,6}?)[ \\t]+"
        + "(" + finishedTime + "|ago)(?!['’\\w])"

    /// A finished time, a subject of up to three words, then a present perfect.
    fileprivate static let timeThenVerb = "\\b(?:" + finishedTime
        + "|(?:(?:a|an|one|two|three|four|five|six|seven|eight|nine|ten|few|several|some|many|couple|of|\\d+)[ \\t]+){1,3}"
        + "(?:second|minute|hour|day|week|month|year)s?[ \\t]+ago|long[ \\t]+ago|a[ \\t]+while[ \\t]+ago)"
        + ",?[ \\t]+((?:[\\w'’\\-]+[ \\t]+){0,3}?)"
        + "(?:(I|you|we|they)(['’]ve)|(have|has))[ \\t]+(been[ \\t]+)?([a-z]+)\\b"

    /// Before "have", these make it something other than the present perfect.
    fileprivate static let wordsBeforeHave: Set<String> = [
        "should", "would", "could", "must", "might", "may", "will", "shall", "can", "to", "not", "never",
        "ought", "cannot", "probably", "possibly", "perhaps", "maybe"
    ]

    /// Words that begin, or belong to, another clause.
    private static let clauseWords: Set<String> = [
        "that", "which", "who", "whom", "whose", "when", "while", "whilst", "because", "although", "though",
        "but", "if", "since", "as", "so", "until", "till", "before", "after", "where", "than", "whether",
        "unless", "once", "is", "are", "was", "were", "am", "be", "been", "being", "do", "does", "did", "has",
        "have", "had", "will", "would", "can", "could", "should", "may", "might", "must", "shall"
    ]

    /// Before "last week" these make it a stretch of time that runs up to now
    /// ("for the last week"), or someone's last one ("my last week").
    private static let stretchWords: Set<String> = [
        "the", "my", "your", "his", "her", "our", "their", "its", "this", "that", "a", "an", "any", "every",
        "each", "of", "in", "for", "over", "during", "within", "past", "by", "from"
    ]

    /// Past participles that differ from "-ed", each with its simple past.
    fileprivate static let pastForms: [String: String] = [
        "gone": "went", "seen": "saw", "done": "did", "eaten": "ate", "taken": "took", "written": "wrote",
        "given": "gave", "come": "came", "become": "became", "made": "made", "got": "got", "gotten": "got",
        "said": "said", "told": "told", "met": "met", "bought": "bought", "sent": "sent", "spoken": "spoke",
        "known": "knew", "left": "left", "found": "found", "had": "had", "heard": "heard", "read": "read",
        "thought": "thought", "brought": "brought", "paid": "paid", "lost": "lost", "forgotten": "forgot",
        "begun": "began", "driven": "drove", "flown": "flew", "run": "ran", "sold": "sold", "slept": "slept",
        "spent": "spent", "stood": "stood", "understood": "understood", "won": "won", "worn": "wore",
        "chosen": "chose", "broken": "broke", "drunk": "drank", "fallen": "fell", "felt": "felt",
        "held": "held", "kept": "kept", "led": "led", "built": "built", "caught": "caught", "taught": "taught",
        "sat": "sat", "put": "put", "cut": "cut", "set": "set", "let": "let", "shown": "showed",
        "grown": "grew", "drawn": "drew", "thrown": "threw", "risen": "rose", "ridden": "rode",
        "rung": "rang", "sung": "sang", "swum": "swam", "stolen": "stole", "woken": "woke", "hidden": "hid",
        "bitten": "bit", "beaten": "beat", "hurt": "hurt", "hit": "hit", "cost": "cost", "lent": "lent",
        "meant": "meant", "shut": "shut", "struck": "struck", "sworn": "swore", "torn": "tore",
        "dealt": "dealt", "fed": "fed", "fought": "fought", "hung": "hung", "shot": "shot", "shaken": "shook",
        "frozen": "froze", "blown": "blew", "withdrawn": "withdrew", "undertaken": "undertook",
        "mistaken": "mistook", "forgiven": "forgave", "overcome": "overcame", "rewritten": "rewrote",
        "redone": "redid", "undone": "undid", "laid": "laid", "sought": "sought", "bound": "bound",
        "bent": "bent", "dug": "dug", "lit": "lit", "quit": "quit", "split": "split", "spread": "spread",
        "stuck": "stuck", "swept": "swept", "wept": "wept", "sunk": "sank", "sprung": "sprang",
        "shrunk": "shrank", "forbidden": "forbade", "arisen": "arose", "awoken": "awoke", "proven": "proved",
        "learnt": "learnt", "dreamt": "dreamt", "burnt": "burnt", "spelt": "spelt", "leant": "leant",
        "knelt": "knelt"
    ]

    /// The simple pasts themselves, for "has went" and the like.
    private static let simplePasts = Set(pastForms.values)

    /// Words in "-ed" that are no verb's past.
    private static let notPasts: Set<String> = [
        "hundred", "sacred", "naked", "wicked", "hatred", "kindred", "wretched", "rugged", "ragged", "beloved"
    ]

    /// "visited", "finished": a regular past, which is also its own participle.
    fileprivate static func endsLikePast(_ word: String) -> Bool {
        word.count >= 4 && word.hasSuffix("ed") && !word.hasSuffix("eed") && !notPasts.contains(word)
    }

    /// The simple past that goes with the word after "have": "gone" gives
    /// "went", "visited" stays as it is, and "went" (as in "has went") too.
    fileprivate static func simplePast(of word: String) -> String? {
        if let past = pastForms[word] {
            return past
        }
        return simplePasts.contains(word) || endsLikePast(word) ? word : nil
    }

    private static func looksLikeVerb(_ word: String) -> Bool {
        pastForms[word] != nil || simplePasts.contains(word) || endsLikePast(word)
    }

    /// Whether the words between the verb and the time are plainly part of
    /// the same clause: no "that" or "since", no second verb, no new subject.
    fileprivate static func isOneClause(_ between: String, before time: String) -> Bool {
        let words = between.lowercased().split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        for (index, word) in words.enumerated() {
            if clauseWords.contains(word) || looksLikeVerb(word) || word == "and" || word == "or" {
                return false
            }
            if ["i", "he", "she", "we", "they"].contains(word) || (word == "you" && index > 0) {
                return false
            }
        }
        if time.lowercased().hasPrefix("last"), let final = words.last, stretchWords.contains(final) {
            return false
        }
        return true
    }

    /// Whether the words between the time and "have" are a simple subject.
    fileprivate static func isPlainSubject(_ subject: String) -> Bool {
        let words = subject.lowercased().split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        return !words.contains { clauseWords.contains($0) || looksLikeVerb($0) }
    }

    fileprivate static let allowedRepeats: Set<String> = [
        "that", "had", "very", "really", "so", "no", "bye", "ha", "knock", "there", "now", "tut", "hear", "well"
    ]

    fileprivate static let abbreviations: [String] = [
        "e.g.", "i.e.", "etc.", "vs.", "approx.", "mr.", "mrs.", "ms.", "dr.", "st.", "no.", "inc.", "ltd.", "co.", "p.s."
    ]

    fileprivate static let politeMarkers: [String] = [
        "please", "would you", "could you", "grateful", "kindly", "thank you", "many thanks",
        "appreciate", "i am afraid", "i'm afraid", "wouldn't mind", "if i may", "might i",
        "may i", "apologise", "apologies", "pardon", "excuse me", "be so kind"
    ]

    fileprivate static let poshMarkers: [String] = [
        "splendid", "marvellous", "delightful", "indeed", "most kind", "delighted", "frightfully",
        "i should be", "i should like", "rather", "ever so", "terribly", "jolly", "one might",
        "be so kind", "most grateful", "how do you do", "lovely", "awfully", "quite right"
    ]

    fileprivate static let friendlyMarkers: [String] = [
        "thanks", "cheers", "hope you", "hi ", "hello", "great", "glad", "happy to", "no worries",
        "looking forward", "lovely", "brilliant", "!"
    ]

    fileprivate static func courtesyRules(for tone: WritingTone) -> [PhraseRule] {
        switch tone {
        case .poshPolite: poshCourtesy
        case .formal: formalCourtesy
        case .friendly: friendlyCourtesy
        }
    }

    fileprivate static let poshCourtesy: [PhraseRule] = [
        .courtesy("i want to", "I should like to", "Turns a blunt wish into polished, courteous British English.", guarded: true),
        .courtesy("i want", "I would be grateful for", "Turns a direct demand into a courteous request.", guarded: true),
        .courtesy("i need you to", "I should be most grateful if you would", "Asks rather than instructs.", guarded: true),
        .courtesy("i need", "I should be grateful if I could have", "Makes the request more considered and polite.", guarded: true),
        .courtesy("i said", "I respectfully mentioned", "Uses more considered and diplomatic wording.", guarded: true),
        .courtesy("can you", "Would you be so kind as to", "Makes a direct request especially courteous.", guarded: true),
        .courtesy("can i", "might I", "“Might I” is the more gracious way to ask.", guarded: true),
        .courtesy("can we", "might we", "“Might we” is the more gracious way to ask.", guarded: true),
        .courtesy("you need to", "May I kindly ask you to", "Replaces a demand with a courteous request.", guarded: true),
        .courtesy("you have to", "I would ask that you", "Replaces a demand with a courteous request.", guarded: true),
        .courtesy("you must", "might I ask that you", "Softens an instruction into a request.", guarded: true),
        .courtesy("you should", "you might wish to", "Offers advice without instructing.", guarded: true),
        .courtesy("give me", "Could I please have", "Uses a softer, more courteous request.", position: .sentenceStart),
        .courtesy("gimme", "Could I please have", "Uses a softer, more courteous request.", position: .sentenceStart),
        .courtesy("send me", "Would you be so kind as to send me", "Makes the request more courteous.", position: .sentenceStart),
        .courtesy("tell me", "Would you mind telling me", "Asks rather than commands.", position: .sentenceStart),
        .courtesy("fix this", "Would you please be able to look into this", "Turns a command into a courteous request.", position: .sentenceStart),
        .courtesy("do this", "Would you be so kind as to do this", "Turns a command into a courteous request.", position: .sentenceStart),
        .courtesy("call me", "Would you be so kind as to call me", "Turns a command into a courteous request.", position: .sentenceStart),
        .courtesy("you are wrong", "I wonder if we might reconsider that point", "Disagrees without sounding confrontational."),
        .courtesy("you're wrong", "I wonder if we might reconsider that point", "Disagrees without sounding confrontational."),
        .courtesy("that's wrong", "I am not sure that is quite right", "Disagrees without sounding confrontational."),
        .courtesy("that is wrong", "I am not sure that is quite right", "Disagrees without sounding confrontational."),
        .courtesy("this is wrong", "I am not sure this is quite right", "Disagrees without sounding confrontational."),
        .courtesy("i disagree", "I am not sure I entirely agree", "Expresses disagreement more diplomatically."),
        .courtesy("not possible", "rather difficult at present", "Uses measured British phrasing."),
        .courtesy("i don't like", "I am not entirely comfortable with", "Expresses disagreement more diplomatically."),
        .courtesy("i hate", "I am not terribly fond of", "British understatement does the work here.", guarded: true),
        .courtesy("i don't want", "I would rather not have", "Declines gently.", guarded: true),
        .courtesy("i don't care", "I have no strong feelings either way", "Avoids sounding dismissive.", guarded: true),
        .courtesy("i don't know", "I am afraid I am not certain", "A softer way to admit uncertainty.", guarded: true),
        .courtesy("i can't", "I am afraid I am unable to", "Declines with a polite British expression.", guarded: true),
        .courtesy("i cannot", "I am afraid I am unable to", "Declines with a polite British expression.", guarded: true),
        .courtesy("why didn't you", "might I ask why you did not", "Asks without accusing."),
        .courtesy("please hurry", "I should be grateful if this could be attended to promptly", "Makes urgency polite and professional."),
        .courtesy("hurry up", "do make haste, if you would", "Makes urgency polite."),
        .courtesy("asap", "at your earliest convenience", "Makes urgency polite and professional."),
        .courtesy("as soon as possible", "at your earliest convenience", "Makes urgency polite and professional."),
        .courtesy("that is bad", "that could benefit from further refinement", "Offers constructive rather than blunt feedback."),
        .courtesy("that's bad", "that could benefit from further refinement", "Offers constructive rather than blunt feedback."),
        .courtesy("this is bad", "this could benefit from further refinement", "Offers constructive rather than blunt feedback."),
        .courtesy("i'm sorry", "I do apologise", "A more gracious apology."),
        .courtesy("i am sorry", "I do apologise", "A more gracious apology."),
        .courtesy("sorry", "I do apologise", "A more gracious apology.", notAfter: [
            // "Sorry" on its own is an apology; after these it is a describing word.
            "very", "so", "really", "terribly", "truly", "awfully", "deeply", "too", "quite", "rather",
            "how", "not", "am", "i'm", "im", "is", "are", "was", "were", "be", "being", "been",
            "feel", "feels", "feeling", "felt", "look", "looks", "looked", "sound", "sounds", "sounded",
            "seem", "seems", "seemed", "you're", "we're", "they're", "he's", "she's", "a"
        ]),
        .courtesy("no problem", "not at all", "A more gracious reply to thanks."),
        .courtesy("no worries", "not at all", "A more gracious reply to thanks."),
        .courtesy("you're welcome", "it was my pleasure", "A more gracious reply to thanks."),
        .courtesy("shut up", "might I ask for a moment's quiet", "Rather kinder."),
        .courtesy("let me know", "do let me know", "A warmer, more British turn of phrase.", notAfter: ["do", "will", "to", "please", "you'll"]),
        .courtesy("hey", "Hello", "Uses a more polished greeting.", position: .sentenceStart),
        .courtesy("thanks", "Thank you very much", "Uses a more gracious expression of thanks.", notAfter: ["many", "with", "of", "my", "our", "no", "give", "gave"]),
        .courtesy("okay", "Certainly", "Uses more polished British acknowledgement.", position: .standaloneReply),
        .courtesy("ok", "Certainly", "Uses more polished British acknowledgement.", position: .standaloneReply),
        .courtesy("no", "I am afraid not", "Declines with a polite British expression.", position: .standaloneReply),
        .courtesy("nope", "I am afraid not", "Declines with a polite British expression.", position: .standaloneReply),
        .courtesy("yes", "Certainly", "Responds with polished agreement.", position: .standaloneReply),
        .courtesy("yeah", "Certainly", "Responds with polished agreement.", position: .standaloneReply),
        .courtesy("what", "I beg your pardon", "Much more gracious than a bare “what?”.", position: .standaloneReply)
    ]

    fileprivate static let formalCourtesy: [PhraseRule] = [
        .courtesy("can you", "could you please", "Uses more formal request wording.", guarded: true),
        .courtesy("thanks", "Thank you", "Uses a formal expression of thanks.", notAfter: ["many", "with", "of", "my", "our", "no"]),
        .courtesy("hey", "Hello", "Uses a formal greeting.", position: .sentenceStart),
        .courtesy("give me", "please provide", "Uses formal, direct wording.", position: .sentenceStart),
        .courtesy("i want", "I would like", "Uses more formal request wording.", guarded: true),
        .courtesy("i need", "I require", "Uses more formal request wording.", guarded: true),
        .courtesy("asap", "as soon as possible", "Spells out an informal abbreviation."),
        .courtesy("can't", "cannot", "Formal writing avoids contractions."),
        .courtesy("don't", "do not", "Formal writing avoids contractions."),
        .courtesy("won't", "will not", "Formal writing avoids contractions."),
        .courtesy("isn't", "is not", "Formal writing avoids contractions."),
        .courtesy("doesn't", "does not", "Formal writing avoids contractions."),
        .courtesy("didn't", "did not", "Formal writing avoids contractions."),
        .courtesy("couldn't", "could not", "Formal writing avoids contractions."),
        .courtesy("wouldn't", "would not", "Formal writing avoids contractions."),
        .courtesy("shouldn't", "should not", "Formal writing avoids contractions."),
        .courtesy("i'm", "I am", "Formal writing avoids contractions."),
        .courtesy("i've", "I have", "Formal writing avoids contractions."),
        .courtesy("i'll", "I will", "Formal writing avoids contractions."),
        .courtesy("it's", "it is", "Formal writing avoids contractions."),
        .courtesy("that's", "that is", "Formal writing avoids contractions."),
        .courtesy("there's", "there is", "Formal writing avoids contractions."),
        .courtesy("we're", "we are", "Formal writing avoids contractions."),
        .courtesy("they're", "they are", "Formal writing avoids contractions."),
        .courtesy("you're", "you are", "Formal writing avoids contractions."),
        .courtesy("let's", "let us", "Formal writing avoids contractions."),
        .courtesy("gonna", "going to", "Uses standard wording."),
        .courtesy("wanna", "want to", "Uses standard wording."),
        .courtesy("a lot of", "a great deal of", "Uses more formal wording."),
        .courtesy("kids", "children", "Uses more formal wording.")
    ]

    fileprivate static let friendlyCourtesy: [PhraseRule] = [
        .courtesy("i want", "I’d like", "Keeps the request friendly and natural.", guarded: true),
        .courtesy("can you", "could you", "Softens the request.", guarded: true),
        .courtesy("give me", "could you send me", "Uses friendlier request wording.", position: .sentenceStart)
    ]

    fileprivate static let vocabularyPhrases: [PhraseRule] = [
        .vocab("very good", "splendid"),
        .vocab("really good", "splendid"),
        .vocab("very nice", "delightful"),
        .vocab("really nice", "delightful"),
        .vocab("very bad", "rather dreadful"),
        .vocab("very happy", "delighted"),
        .vocab("very sad", "rather downcast"),
        .vocab("very big", "enormous"),
        .vocab("very small", "tiny"),
        .vocab("very important", "of the utmost importance"),
        .vocab("very tired", "rather weary"),
        .vocab("very angry", "rather cross"),
        .vocab("very funny", "most amusing"),
        .vocab("very kind", "most kind"),
        .vocab("very interesting", "most interesting"),
        .vocab("very sorry", "terribly sorry"),
        .vocab("really sorry", "terribly sorry"),
        .vocab("so sorry", "terribly sorry"),
        .vocab("pretty good", "rather good"),
        .vocab("a lot of", "a great deal of"),
        .vocab("lots of", "a good many"),
        .vocab("thank you so much", "thank you ever so much"),
        .vocab("thanks a lot", "thank you ever so much"),
        .vocab("thanks so much", "thank you ever so much"),
        .vocab("nice to meet you", "how do you do", "The traditional British greeting on being introduced."),
        .vocab("pleased to meet you", "how do you do", "The traditional British greeting on being introduced."),
        .vocab("i guess", "I suppose", "“I suppose” is the British idiom."),
        .vocab("two weeks", "a fortnight", "A thoroughly British measure of time."),
        .vocab("reach out", "get in touch", "Plain British English in place of business jargon."),
        .vocab("touch base", "catch up", "Plain British English in place of business jargon."),
        .vocab("going forward", "in future", "Plain British English in place of business jargon."),
        .vocab("right away", "straight away", "“Straight away” is the British idiom."),
        .vocab("cell phone", "mobile phone", "The British term."),
        .vocab("parking lot", "car park", "The British term."),
        .vocab("zip code", "postcode", "The British term."),
        .vocab("french fries", "chips", "The British term."),
        .vocab("good job", "well done"),
        .vocab("great job", "jolly well done"),
        .vocab("no way", "surely not"),
        .vocab("have a good day", "have a lovely day"),
        .vocab("have a nice day", "have a lovely day"),
        .vocab("for sure", "certainly"),
        .vocab("my bad", "my mistake, I do apologise"),
        .vocab("hang on", "one moment, please"),
        .vocab("hold on", "one moment, please"),
        .vocab("figure out", "work out", "“Work out” is the British idiom."),
        .vocab("fill out", "fill in", "“Fill in” is the British idiom."),
        .vocab("on the weekend", "at the weekend", "“At the weekend” is the British idiom."),
        .vocab("in the hospital", "in hospital", "British English drops the article here."),
        .vocab("write me", "write to me", "British English keeps the “to”."),
        .vocab("y'all", "you all"),
        .vocab("ain't", "is not")
    ]

    fileprivate static let wordyPhrases: [PhraseRule] = [
        .wordy("in order to", "to"),
        .wordy("at this point in time", "now"),
        .wordy("at the present time", "at present"),
        .wordy("due to the fact that", "because"),
        .wordy("in spite of the fact that", "although"),
        .wordy("despite the fact that", "although"),
        .wordy("in the event that", "if"),
        .wordy("for the purpose of", "for"),
        .wordy("with regard to", "regarding"),
        .wordy("with reference to", "regarding"),
        .wordy("in the near future", "soon"),
        .wordy("a large number of", "many"),
        .wordy("the majority of", "most"),
        .wordy("on a daily basis", "daily"),
        .wordy("on a weekly basis", "weekly"),
        .wordy("on a regular basis", "regularly"),
        .wordy("in close proximity to", "near"),
        .wordy("has the ability to", "can"),
        .wordy("is able to", "can"),
        .wordy("make a decision", "decide"),
        .wordy("take into consideration", "consider"),
        .wordy("come to the conclusion", "conclude"),
        .wordy("each and every", "every"),
        .wordy("first and foremost", "first"),
        .wordy("end result", "result"),
        .wordy("free gift", "gift"),
        .wordy("past history", "history"),
        .wordy("future plans", "plans"),
        .wordy("absolutely essential", "essential"),
        .wordy("i think that", "I think"),
        .wordy("the reason why is because", "because"),
        .wordy("whether or not", "whether"),
        .wordy("prior to", "before"),
        .wordy("subsequent to", "after"),
        .wordy("at all times", "always"),
        .wordy("until such time as", "until"),
        .wordy("with the exception of", "except for"),
        .wordy("very unique", "unique"),
        .wordy("revert back", "revert"),
        .wordy("return back", "return"),
        .wordy("repeat again", "repeat"),
        .wordy("in my personal opinion", "in my opinion")
    ]

    fileprivate static let stockPhrases: [PhraseRule] = [
        .stock("delve into", "explore"),
        .stock("delves into", "explores"),
        .stock("in today's fast-paced world", "today"),
        .stock("in today's digital age", "today"),
        .stock("it's important to note that", "note that"),
        .stock("it is important to note that", "note that"),
        .stock("it's worth noting that", "note that"),
        .stock("it is worth noting that", "note that"),
        .stock("at the end of the day", "ultimately"),
        .stock("a testament to", "proof of"),
        .stock("a rich tapestry of", "a mix of"),
        .stock("tapestry of", "mix of"),
        .stock("navigate the complexities of", "handle"),
        .stock("navigating the complexities of", "handling"),
        .stock("in the realm of", "in"),
        .stock("plays a crucial role in", "is central to"),
        .stock("play a crucial role in", "are central to"),
        .stock("plays a pivotal role in", "is central to"),
        .stock("leverage", "use"),
        .stock("leverages", "uses"),
        .stock("leveraging", "using"),
        .stock("utilize", "use"),
        .stock("utilise", "use"),
        .stock("utilizing", "using"),
        .stock("utilising", "using"),
        .stock("game-changer", "breakthrough"),
        .stock("cutting-edge", "advanced"),
        .stock("seamlessly", "smoothly"),
        .stock("unlock the potential of", "make the most of"),
        .stock("unlock the full potential of", "make the most of"),
        .stock("embark on a journey", "begin"),
        .stock("as a matter of fact", "in fact"),
        .stock("for all intents and purposes", "in effect"),
        .stock("last but not least", "finally"),
        .stock("i hope this email finds you well", "I hope you are well"),
        .stock("i hope this message finds you well", "I hope you are well"),
        .stock("please do not hesitate to", "please"),
        .stock("please don't hesitate to", "please")
    ]

    fileprivate static let commonErrors: [PhraseRule] = [
        .error("could of", "could have", "“Could have” is the correct form."),
        .error("should of", "should have", "“Should have” is the correct form."),
        .error("would of", "would have", "“Would have” is the correct form."),
        .error("must of", "must have", "“Must have” is the correct form."),
        .error("alot", "a lot", "“A lot” is two words."),
        .error("irregardless", "regardless", "“Regardless” is the standard word."),
        .error("off of", "off", "The “of” is not needed."),
        .error("different than", "different from", "British English prefers “different from”."),
        .error("comprised of", "composed of", "“Composed of” is the standard form."),
        .error("try and", "try to", "“Try to” is the standard form in careful writing."),
        .error("should to", "should", "“Should” is not followed by “to”."),
        .error("more better", "better", "“Better” is already comparative."),
        .error("most best", "best", "“Best” is already superlative.")
    ]

    fileprivate static let britishVocabulary: [String: String] = [
        "vacation": "holiday", "apartment": "flat", "elevator": "lift", "sidewalk": "pavement",
        "trash": "rubbish", "garbage": "rubbish", "cookie": "biscuit", "cookies": "biscuits",
        "candy": "sweets", "truck": "lorry", "trucks": "lorries", "gasoline": "petrol",
        "soccer": "football", "movie": "film", "movies": "films", "pants": "trousers",
        "sneakers": "trainers", "diaper": "nappy", "diapers": "nappies", "faucet": "tap",
        "flashlight": "torch", "freeway": "motorway", "eggplant": "aubergine",
        "zucchini": "courgette", "drugstore": "chemist", "math": "maths", "mom": "mum",
        "gotten": "got", "takeout": "takeaway", "awesome": "marvellous", "yep": "yes",
        "gonna": "going to", "wanna": "want to", "gotta": "have got to", "kinda": "rather",
        "kids": "children", "maybe": "perhaps", "toilet": "lavatory", "restroom": "lavatory",
        "couch": "sofa", "serviette": "napkin", "fries": "chips", "mailbox": "postbox",
        "mailman": "postman", "cellphone": "mobile", "sweater": "jumper", "closet": "wardrobe",
        "stroller": "pushchair", "crib": "cot", "stove": "cooker", "anyways": "anyway",
        "oftentimes": "often", "normalcy": "normality", "burglarize": "burgle",
        "transportation": "transport", "expiration": "expiry", "obligated": "obliged",
        "upcoming": "forthcoming", "fyi": "for your information", "thru": "through",
        "tonite": "tonight", "pls": "please", "plz": "please", "thx": "thank you",
        "btw": "by the way", "tbh": "to be honest", "imo": "in my opinion",
        "idk": "I do not know", "cuz": "because", "coz": "because", "toward": "towards",
        "afterward": "afterwards", "automobile": "motor car", "sophomore": "second-year",
        "overpass": "flyover", "windshield": "windscreen", "sidewalks": "pavements",
        "apartments": "flats", "vacations": "holidays", "elevators": "lifts"
    ]

    fileprivate static let britishSpellings: [String: String] = makeBritishSpellings()

    private static func makeBritishSpellings() -> [String: String] {
        var map: [String: String] = [:]

        // -or → -our
        let ourStems = [
            "color", "favor", "flavor", "honor", "humor", "labor", "neighbor", "rumor", "behavior",
            "harbor", "savior", "vapor", "vigor", "odor", "armor", "endeavor", "parlor", "rigor",
            "tumor", "valor", "candor", "clamor", "demeanor", "fervor", "splendor", "savor"
        ]
        for stem in ourStems {
            let british = String(stem.dropLast(2)) + "our"
            for suffix in ["", "s", "ed", "ing", "ful", "less"] {
                map[stem + suffix] = british + suffix
            }
        }

        // -ize → -ise
        let izeRoots = [
            "organiz", "realiz", "recogniz", "apologiz", "prioritiz", "summariz", "emphasiz",
            "criticiz", "customiz", "finaliz", "minimiz", "maximiz", "optimiz", "authoriz",
            "categoriz", "specializ", "standardiz", "utiliz", "visualiz", "memoriz", "moderniz",
            "sympathiz", "symboliz", "characteriz", "capitaliz", "centraliz", "civiliz",
            "familiariz", "generaliz", "harmoniz", "hospitaliz", "initializ", "jeopardiz",
            "legaliz", "localiz", "materializ", "mobiliz", "monetiz", "neutraliz", "normaliz",
            "personaliz", "populariz", "publiciz", "rationaliz", "stabiliz", "subsidiz",
            "synchroniz", "itemiz", "patroniz", "scrutiniz", "socializ", "theoriz", "penaliz",
            "digitiz", "energiz", "fertiliz", "immuniz", "incentiviz", "mesmeriz", "terroriz",
            "vandaliz", "victimiz", "agoniz", "antagoniz", "coloniz", "economiz", "fantasiz",
            "idealiz", "improvis", "liberaliz", "magnetiz", "nationaliz", "privatiz", "revolutioniz",
            "steriliz", "supervis", "womaniz", "verbaliz", "vocaliz", "womaniz", "empathiz"
        ].filter { $0.hasSuffix("z") }
        for root in izeRoots {
            let british = String(root.dropLast()) + "s"
            for suffix in ["e", "es", "ed", "ing", "ation", "ations", "er", "ers"] {
                map[root + suffix] = british + suffix
            }
        }
        for root in ["analyz", "paralyz", "catalyz", "breathalyz"] {
            let british = String(root.dropLast()) + "s"
            for suffix in ["e", "es", "ed", "ing", "er", "ers"] {
                map[root + suffix] = british + suffix
            }
        }

        let pairs: [(String, String)] = [
            ("favorite", "favourite"), ("favorites", "favourites"), ("favorable", "favourable"),
            ("favorably", "favourably"), ("unfavorable", "unfavourable"), ("honorable", "honourable"),
            ("honorably", "honourably"), ("dishonor", "dishonour"), ("neighborhood", "neighbourhood"),
            ("neighborhoods", "neighbourhoods"), ("neighborly", "neighbourly"), ("colorful", "colourful"),
            ("behavioral", "behavioural"), ("flavorful", "flavourful"), ("savory", "savoury"),
            ("discolor", "discolour"), ("discolored", "discoloured"),
            ("center", "centre"), ("centers", "centres"), ("centered", "centred"), ("centering", "centring"),
            ("theater", "theatre"), ("theaters", "theatres"), ("liter", "litre"), ("liters", "litres"),
            ("milliliter", "millilitre"), ("milliliters", "millilitres"), ("kilometer", "kilometre"),
            ("kilometers", "kilometres"), ("centimeter", "centimetre"), ("centimeters", "centimetres"),
            ("millimeter", "millimetre"), ("millimeters", "millimetres"), ("fiber", "fibre"),
            ("fibers", "fibres"), ("caliber", "calibre"), ("somber", "sombre"), ("specter", "spectre"),
            ("luster", "lustre"), ("meager", "meagre"), ("saber", "sabre"),
            ("maneuver", "manoeuvre"), ("maneuvers", "manoeuvres"), ("maneuvered", "manoeuvred"),
            ("maneuvering", "manoeuvring"),
            ("defense", "defence"), ("offense", "offence"), ("pretense", "pretence"),
            ("catalog", "catalogue"), ("catalogs", "catalogues"),
            ("canceled", "cancelled"), ("canceling", "cancelling"), ("traveled", "travelled"),
            ("traveling", "travelling"), ("traveler", "traveller"), ("travelers", "travellers"),
            ("modeled", "modelled"), ("modeling", "modelling"), ("labeled", "labelled"),
            ("labeling", "labelling"), ("leveled", "levelled"), ("leveling", "levelling"),
            ("fueled", "fuelled"), ("fueling", "fuelling"), ("signaled", "signalled"),
            ("signaling", "signalling"), ("counselor", "counsellor"), ("counselors", "counsellors"),
            ("counseling", "counselling"), ("jewelry", "jewellery"), ("jeweler", "jeweller"),
            ("marvelous", "marvellous"), ("woolen", "woollen"), ("quarreled", "quarrelled"),
            ("dialed", "dialled"), ("dialing", "dialling"), ("totaled", "totalled"),
            ("equaled", "equalled"), ("channeled", "channelled"), ("funneled", "funnelled"),
            ("tunneled", "tunnelled"), ("shoveled", "shovelled"), ("reveled", "revelled"),
            ("rivaled", "rivalled"), ("swiveled", "swivelled"), ("unraveled", "unravelled"),
            ("worshiped", "worshipped"), ("worshiping", "worshipping"),
            ("fulfill", "fulfil"), ("fulfillment", "fulfilment"), ("enroll", "enrol"),
            ("enrollment", "enrolment"), ("installment", "instalment"), ("installments", "instalments"),
            ("skillful", "skilful"), ("willful", "wilful"), ("distill", "distil"), ("instill", "instil"),
            ("appall", "appal"),
            ("gray", "grey"), ("aluminum", "aluminium"), ("airplane", "aeroplane"),
            ("airplanes", "aeroplanes"), ("cozy", "cosy"), ("plow", "plough"),
            ("skeptical", "sceptical"), ("skeptic", "sceptic"), ("skepticism", "scepticism"),
            ("pajamas", "pyjamas"), ("mustache", "moustache"), ("mold", "mould"), ("moldy", "mouldy"),
            ("smolder", "smoulder"), ("aging", "ageing"), ("acknowledgment", "acknowledgement"),
            ("artifact", "artefact"), ("artifacts", "artefacts"), ("donut", "doughnut"),
            ("donuts", "doughnuts"), ("omelet", "omelette"), ("anemia", "anaemia"),
            ("pediatric", "paediatric"), ("pediatrician", "paediatrician"),
            ("encyclopedia", "encyclopaedia"), ("fetus", "foetus"), ("diarrhea", "diarrhoea"),
            ("leukemia", "leukaemia"), ("orthopedic", "orthopaedic"), ("esthetic", "aesthetic"),
            ("archeology", "archaeology"), ("specialty", "speciality"), ("sulfur", "sulphur"),
            ("likable", "likeable"), ("sizable", "sizeable"), ("livable", "liveable"),
            ("licorice", "liquorice"), ("chili", "chilli"), ("phony", "phoney"), ("furor", "furore"),
            ("mollusk", "mollusc"), ("carburetor", "carburettor"), ("tranquility", "tranquillity"),
            ("jewelery", "jewellery"), ("draftsman", "draughtsman"), ("plowed", "ploughed")
        ]
        for (american, british) in pairs {
            map[american] = british
        }
        return map
    }
}
