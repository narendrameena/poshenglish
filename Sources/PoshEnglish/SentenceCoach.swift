import AppKit
import PoshEnglishCore

/// Quietly proofreads finished sentences with Apple Intelligence, one at a
/// time, once typing has paused. Each sentence is looked at only once.
///
/// What is remembered: for a sentence that was fine, a hash and nothing else;
/// for a sentence with a correction, its wording, until `forgetText()`.
@MainActor
final class SentenceCoach {
    /// Called when a new correction is ready to show.
    var onUpdate: (() -> Void)?
    /// Called when proofreading starts and when the last sentence is done.
    var onBusyChange: ((Bool) -> Void)?

    private let analyser = LocalWritingAnalyser()
    private var corrections: [String: String] = [:]
    private var checked = Set<Int>()
    private var queue: [String] = []
    private var inFlight: String?
    private var worker: Task<Void, Never>?
    private var timer: Timer?
    private var openTimer: Timer?

    /// True while a sentence is being proofread or is waiting its turn.
    var isBusy: Bool {
        worker != nil || inFlight != nil
    }

    /// On when the setting is on, this Mac has Apple Intelligence, and the
    /// battery is not being spared.
    static var isEnabled: Bool {
        PoshSettings.shared.sentenceCheck
            && AppleIntelligence.isAvailable
            && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    /// Corrections already known for the sentences of `text`, placed in `text`.
    /// A sentence with a few slips gives one suggestion for each; a sentence
    /// that needed rewriting gives one suggestion for the whole of it.
    func suggestions(in text: String) -> [WritingSuggestion] {
        guard !corrections.isEmpty, PoshSettings.shared.sentenceCheck else { return [] }
        let source = text as NSString
        var found: [WritingSuggestion] = []
        for range in analyser.sentenceRanges(in: text) {
            let sentence = source.substring(with: range)
            guard let corrected = corrections[sentence] else { continue }
            let hunks = SentenceDiff.hunks(from: sentence, to: corrected)
            guard !hunks.isEmpty else { continue }
            let changed = hunks.reduce(0) { $0 + $1.range.length }
            if hunks.count > 4 || changed * 10 > range.length * 6 {
                found.append(WritingSuggestion(
                    range: range,
                    title: "Grammar",
                    explanation: "This sentence reads better rewritten. Suggested by Apple Intelligence on this Mac.",
                    replacement: corrected,
                    kind: .punctuation
                ))
            } else {
                for hunk in hunks {
                    found.append(WritingSuggestion(
                        range: NSRange(location: range.location + hunk.range.location, length: hunk.range.length),
                        title: "Grammar",
                        explanation: "Suggested by Apple Intelligence on this Mac.",
                        replacement: hunk.replacement,
                        kind: .punctuation
                    ))
                }
            }
        }
        return found
    }

    /// Looks at the sentences of `text` that have not been seen before, once
    /// typing has paused. A sentence still being written waits a little longer.
    func review(_ text: String) {
        timer?.invalidate()
        openTimer?.invalidate()
        guard SentenceCoach.isEnabled else { return }

        let source = text as NSString
        let ranges = analyser.sentenceRanges(in: text)
        var finished: [String] = []
        var unfinished: String?
        for (index, range) in ranges.enumerated() {
            let sentence = source.substring(with: range)
            guard isWorthChecking(sentence) else { continue }
            if index == ranges.count - 1, !SentenceCoach.endsSentence(sentence) {
                unfinished = sentence
            } else {
                finished.append(sentence)
            }
        }
        let pending = Array(finished.suffix(30))
        if !pending.isEmpty {
            timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: false) { [weak self] _ in
                Task { @MainActor in self?.enqueue(pending) }
            }
        }
        if let unfinished {
            openTimer = Timer.scheduledTimer(withTimeInterval: 2.8, repeats: false) { [weak self] _ in
                Task { @MainActor in self?.enqueue(pending + [unfinished]) }
            }
        }
    }

    /// Drops every remembered wording, keeping only the hashes of sentences
    /// that were fine. Called when a field in another app loses focus.
    func forgetText() {
        timer?.invalidate()
        openTimer?.invalidate()
        queue.removeAll()
        for sentence in corrections.keys {
            checked.remove(SentenceCoach.key(for: sentence))
        }
        corrections.removeAll()
    }

    // MARK: - Private

    private func enqueue(_ sentences: [String]) {
        queue = sentences.filter { $0 != inFlight && !checked.contains(SentenceCoach.key(for: $0)) }
        guard worker == nil, !queue.isEmpty else { return }
        onBusyChange?(true)
        worker = Task { @MainActor [weak self] in
            // The newest sentence first: it is the one being looked at.
            while let self, let sentence = self.queue.popLast() {
                self.inFlight = sentence
                let corrected = await AppleIntelligence.proofread(sentence)
                self.inFlight = nil
                self.remember(sentence, corrected: corrected)
            }
            self?.worker = nil
            self?.onBusyChange?(false)
        }
    }

    private func remember(_ sentence: String, corrected: String?) {
        if checked.count > 4_000 {
            checked.removeAll()
        }
        checked.insert(SentenceCoach.key(for: sentence))
        guard var corrected else { return }
        // No nagging about a full stop the writer chose to leave off.
        if !SentenceCoach.endsSentence(sentence), let last = corrected.last, ".!?".contains(last) {
            corrected.removeLast()
        }
        guard corrected != sentence, !SentenceDiff.hunks(from: sentence, to: corrected).isEmpty else { return }
        if corrections.count > 400 {
            corrections.removeAll()
        }
        corrections[sentence] = corrected
        // The corrected sentence needs no second look.
        checked.insert(SentenceCoach.key(for: corrected))
        // Remember every half-way stage too, so that accepting one fix keeps
        // the others on show instead of waiting for a fresh proofread.
        let hunks = SentenceDiff.hunks(from: sentence, to: corrected)
        if hunks.count >= 2, hunks.count <= 4 {
            for mask in 1..<((1 << hunks.count) - 1) {
                let partial = NSMutableString(string: sentence)
                for (index, hunk) in hunks.enumerated().reversed() where mask & (1 << index) != 0 {
                    partial.replaceCharacters(in: hunk.range, with: hunk.replacement)
                }
                let stage = partial as String
                if corrections[stage] == nil {
                    corrections[stage] = corrected
                    checked.insert(SentenceCoach.key(for: stage))
                }
            }
        }
        onUpdate?()
    }

    /// Looks at every sentence of `text` straight away. Used by the self-test.
    func checkNow(_ text: String) async {
        let source = text as NSString
        for range in analyser.sentenceRanges(in: text) {
            let sentence = source.substring(with: range)
            guard isWorthChecking(sentence) else { continue }
            let corrected = await AppleIntelligence.proofread(sentence)
            remember(sentence, corrected: corrected)
        }
    }

    /// Prose of a sensible length: not a heading, a link, or a line of code.
    private func isWorthChecking(_ sentence: String) -> Bool {
        guard sentence.count >= 12, sentence.count <= 400,
              !checked.contains(SentenceCoach.key(for: sentence)),
              corrections[sentence] == nil,
              sentence != inFlight else { return false }
        let lower = sentence.lowercased()
        if lower.contains("://") || lower.contains("www.") || sentence.contains("`")
            || sentence.contains("{") || sentence.contains("}") {
            return false
        }
        let words = sentence.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" })
        guard words.count >= 3 else { return false }
        let visible = sentence.filter { !$0.isWhitespace }
        let letters = visible.filter(\.isLetter)
        return letters.count * 10 >= visible.count * 6
    }

    private static func endsSentence(_ sentence: String) -> Bool {
        guard let last = sentence.last(where: { !"\"'”’)]".contains($0) }) else { return false }
        return ".!?…".contains(last)
    }

    private static func key(for sentence: String) -> Int {
        var hasher = Hasher()
        hasher.combine(sentence)
        return hasher.finalize()
    }
}
