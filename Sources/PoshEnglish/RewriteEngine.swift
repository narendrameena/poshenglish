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
        for part in parts(of: text) {
            if Task.isCancelled { break }
            let core = part.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !core.isEmpty else {
                outcome.text += part.joiner + part.text
                continue
            }
            let leading = String(part.text.prefix(while: \.isWhitespace))
            let trailing = String(part.text.reversed().prefix(while: \.isWhitespace).reversed())

            var rewritten: String?
            if modelReady {
                rewritten = await AppleIntelligence.alternatives(for: core, style: style, tone: tone).first
            }
            if Task.isCancelled { break }
            if rewritten != nil {
                outcome.usedModel = true
            } else {
                outcome.usedRules = true
                rewritten = byRules(core, style: style, tone: tone, analyser: analyser)
            }
            outcome.text += part.joiner + leading + (rewritten ?? core) + trailing
            progress(outcome.text)
        }
        return outcome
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
