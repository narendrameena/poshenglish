import Foundation

public struct WritingAnalysis: Sendable {
    public let suggestions: [WritingSuggestion]
    public let rewrittenText: String
    public let metrics: WritingMetrics
    public let score: WritingScore
    public let tone: DetectedTone

    public init(
        suggestions: [WritingSuggestion],
        rewrittenText: String,
        metrics: WritingMetrics,
        score: WritingScore = WritingScore(),
        tone: DetectedTone = .neutral
    ) {
        self.suggestions = suggestions
        self.rewrittenText = rewrittenText
        self.metrics = metrics
        self.score = score
        self.tone = tone
    }
}

public struct WritingMetrics: Equatable, Sendable {
    public let wordCount: Int
    public let sentenceCount: Int
    public let averageWordsPerSentence: Double
    public let readingMinutes: Int
    public let clarityScore: Int
    /// Flesch reading ease, 0 (very hard) to 100 (very easy).
    public let readability: Int
    public let speakingMinutes: Int

    public init(
        wordCount: Int,
        sentenceCount: Int,
        averageWordsPerSentence: Double,
        readingMinutes: Int,
        clarityScore: Int,
        readability: Int = 100,
        speakingMinutes: Int = 0
    ) {
        self.wordCount = wordCount
        self.sentenceCount = sentenceCount
        self.averageWordsPerSentence = averageWordsPerSentence
        self.readingMinutes = readingMinutes
        self.clarityScore = clarityScore
        self.readability = readability
        self.speakingMinutes = speakingMinutes
    }

    public var readabilityLabel: String {
        switch readability {
        case 80...: "Very easy to read"
        case 60..<80: "Plain English"
        case 40..<60: "Fairly demanding"
        default: "Hard going"
        }
    }
}

/// Switches that trade thoroughness for speed, or hide whole groups of suggestions.
public struct AnalysisOptions: Sendable {
    /// Whole-sentence rewrites are only needed in the draft window.
    public var includeSentenceRewrites: Bool
    public var disabledCategories: Set<WritingSuggestion.Category>

    public init(
        includeSentenceRewrites: Bool = true,
        disabledCategories: Set<WritingSuggestion.Category> = []
    ) {
        self.includeSentenceRewrites = includeSentenceRewrites
        self.disabledCategories = disabledCategories
    }
}

/// A 0–100 score overall and for each suggestion category.
public struct WritingScore: Equatable, Sendable {
    public let overall: Int
    public let correctness: Int
    public let clarity: Int
    public let poshness: Int
    public let courtesy: Int

    public init(
        overall: Int = 100,
        correctness: Int = 100,
        clarity: Int = 100,
        poshness: Int = 100,
        courtesy: Int = 100
    ) {
        self.overall = overall
        self.correctness = correctness
        self.clarity = clarity
        self.poshness = poshness
        self.courtesy = courtesy
    }

    public func value(for category: WritingSuggestion.Category) -> Int {
        switch category {
        case .correctness: correctness
        case .clarity: clarity
        case .poshness: poshness
        case .courtesy: courtesy
        }
    }
}

/// How the text is likely to come across to a reader.
public enum DetectedTone: String, CaseIterable, Sendable {
    case curt
    case direct
    case neutral
    case friendly
    case courteous
    case posh

    public var label: String {
        switch self {
        case .curt: "Rather curt"
        case .direct: "Direct"
        case .neutral: "Neutral"
        case .friendly: "Friendly"
        case .courteous: "Courteous"
        case .posh: "Frightfully posh"
        }
    }

    public var emoji: String {
        switch self {
        case .curt: "😬"
        case .direct: "😐"
        case .neutral: "🙂"
        case .friendly: "😊"
        case .courteous: "🎩"
        case .posh: "👑"
        }
    }

    public var advice: String {
        switch self {
        case .curt: "This may read as a demand. Accept the courtesy suggestions to soften it."
        case .direct: "Clear, though a touch blunt. A “please” or “would you” would help."
        case .neutral: "Even and plain. Nothing here should ruffle anyone."
        case .friendly: "Warm and approachable."
        case .courteous: "Polite and considerate. Nicely judged."
        case .posh: "Impeccably gracious. One could hardly be more polished."
        }
    }
}
