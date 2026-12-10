import Foundation
import PoshEnglishCore

/// Rewrites text of any length. Apple Intelligence, the on-device model that
/// also powers Siri, does the writing; the built-in rules step in for any
/// part it cannot do, or when it is switched off.
@MainActor
enum RewriteEngine {
    struct Outcome {
        var text = ""
        var usedModel = false
        var usedRules = false
    }

    /// The most text taken in one go.
    static let longestText = 12_000

    /// - Parameter progress: Called with the text so far after each part, so
    ///   a long piece appears as it is written.
    static func rewrite(
        _ text: String,
        style: RewriteStyle,
        tone: WritingTone,
        progress: (String) -> Void = { _ in }
    ) async -> Outcome {
        let analyser = LocalWritingAnalyser()
        let modelReady = AppleIntelligence.isAvailable
        var outcome = Outcome()
        // A paragraph at a time. Only the words of a paragraph are rewritten;
        // its indentation, its list mark and the line breaks round it go
        // back exactly as they were, so the layout stays the writer's own.
        // What is not prose (code, a heading, a quotation, a signature) is
        // passed through untouched, and a line of a few words, such as a
        // greeting or a sign-off, is tidied without being reworded.
        let units = TextLayout.units(of: text)
        let onlyOne = units.filter { $0.kind != .blank }.count == 1
        for unit in units {
            if Task.isCancelled { break }
            // A single line was handed over to be rewritten, whatever it is.
            guard unit.isProse || (onlyOne && unit.kind != .blank) else {
                var tidy: String?
                if unit.kind == .brief {
                    tidy = await tidied(unit.body, style: style, tone: tone, modelReady: modelReady)
                }
                if Task.isCancelled { break }
                outcome.text += tidy.map { TextLayout.rendering(unit, with: $0) } ?? unit.original
                if tidy != nil {
                    progress(outcome.text)
                }
                continue
            }
            var words = ""
            // A very long paragraph is taken a few sentences at a time.
            let pieces = parts(of: unit.body)
            for part in pieces {
                if Task.isCancelled { break }
                let core = part.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !core.isEmpty else {
                    words += part.joiner + part.text
                    continue
                }
                let leading = String(part.text.prefix(while: \.isWhitespace))
                let trailing = String(part.text.reversed().prefix(while: \.isWhitespace).reversed())

                var rewritten: String?
                if modelReady {
                    rewritten = await AppleIntelligence.alternatives(
                        for: core,
                        style: style,
                        tone: tone,
                        withinLonger: !onlyOne || pieces.count > 1
                    ).first
                }
                if Task.isCancelled { break }
                if rewritten != nil {
                    outcome.usedModel = true
                } else {
                    outcome.usedRules = true
                    rewritten = byRules(core, style: style, tone: tone, analyser: analyser)
                }
                words += part.joiner + leading + (rewritten ?? core) + trailing
            }
            if Task.isCancelled { break }
            outcome.text += TextLayout.rendering(unit, with: words)
            progress(outcome.text)
        }
        return outcome
    }

    /// A line of a few words (a greeting, a sign-off, a short item in a
    /// list) put right without being reworded. The rules see to its
    /// wording; a careful proofread, which keeps to the writer's own words,
    /// sees to its capitals and spelling. Such a line is never handed to
    /// the model to rewrite freely: asked to rewrite "hi sam", a model is
    /// apt to answer it. Nil for the styles that reword or shorten, which
    /// have no business with a greeting, and when nothing changes.
    static func tidied(
        _ words: String,
        style: RewriteStyle,
        tone: WritingTone,
        modelReady: Bool
    ) async -> String? {
        let manner: WritingTone
        switch style {
        case .polish: manner = tone
        case .friendlier: manner = .friendly
        case .moreFormal: manner = .formal
        case .rephrase, .shorten: return nil
        }
        var result = LocalWritingAnalyser().rewrite(words, tone: manner)
        if modelReady, AppleIntelligence.isAvailable, var checked = await AppleIntelligence.proofread(result) {
            // No full stop is added to a greeting or to an item in a list.
            if let last = result.last, !".!?…".contains(last), let end = checked.last, ".!?".contains(end) {
                checked.removeLast()
            }
            result = checked
        }
        return result == words ? nil : result
    }

    /// The instant, rule-based version of each style.
    static func byRules(
        _ text: String,
        style: RewriteStyle,
        tone: WritingTone,
        analyser: LocalWritingAnalyser = LocalWritingAnalyser()
    ) -> String {
        switch style {
        case .polish:
            analyser.polish(text, tone: tone)
        case .rephrase:
            analyser.transform(analyser.polish(text, tone: tone), mode: .rephrase)
        case .shorten:
            analyser.transform(analyser.polish(text, tone: tone), mode: .shorten)
        case .friendlier:
            analyser.polish(text, tone: .friendly)
        case .moreFormal:
            analyser.polish(text, tone: .formal)
        }
    }

    /// Splits long text at paragraph breaks, then at sentence ends, so that
    /// each part is a comfortable size for the on-device model. Joining the
    /// parts with their joiners gives the text back exactly.
    static func parts(of text: String, limit: Int = 1_400) -> [(joiner: String, text: String)] {
        var parts: [(joiner: String, text: String)] = []
        var current = ""
        var joiner = ""
        func close(next: String) {
            parts.append((joiner, current))
            current = ""
            joiner = next
        }
        for (index, line) in text.components(separatedBy: "\n").enumerated() {
            if index > 0 {
                if current.count + 1 + line.count > limit, !current.isEmpty {
                    close(next: "\n")
                } else {
                    current += "\n"
                }
            }
            current += line
            // One very long paragraph: break it at the end of a sentence.
            while current.count > limit {
                let head = String(current.prefix(limit))
                var cut = head.endIndex
                if let stop = head.range(of: #"[.!?]["”’)]?\s"#, options: [.regularExpression, .backwards]) {
                    cut = stop.upperBound
                } else if let space = head.range(of: " ", options: .backwards) {
                    cut = space.upperBound
                }
                let split = current.index(
                    current.startIndex,
                    offsetBy: head.distance(from: head.startIndex, to: cut)
                )
                let rest = String(current[split...])
                current = String(current[..<split])
                close(next: "")
                current = rest
            }
        }
        if !current.isEmpty || parts.isEmpty {
            parts.append((joiner, current))
        }
        return parts
    }
}
