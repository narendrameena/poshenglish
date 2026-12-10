import Foundation

public struct WritingSuggestion: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable {
        case spelling
        case clarity
        case politeness
        case britishEnglish
        case punctuation
        case sentence
        case vocabulary
    }

    /// The four colour-coded groups shown in the widget, the cards and the score.
    public enum Category: String, CaseIterable, Sendable {
        case correctness
        case clarity
        case poshness
        case courtesy

        public var displayName: String {
            switch self {
            case .correctness: "Correctness"
            case .clarity: "Clarity"
            case .poshness: "Poshness"
            case .courtesy: "Courtesy"
            }
        }
    }

    public let id = UUID()
    public let range: NSRange
    public let title: String
    public let explanation: String
    public let replacement: String
    public let kind: Kind
    /// Advisory suggestions explain an issue but have no one-click replacement.
    public let isAdvisory: Bool

    public init(
        range: NSRange,
        title: String,
        explanation: String,
        replacement: String,
        kind: Kind,
        isAdvisory: Bool = false
    ) {
        self.range = range
        self.title = title
        self.explanation = explanation
        self.replacement = replacement
        self.kind = kind
        self.isAdvisory = isAdvisory
    }

    public var category: Category {
        switch kind {
        case .spelling, .punctuation, .britishEnglish: .correctness
        case .clarity: .clarity
        case .vocabulary: .poshness
        case .politeness, .sentence: .courtesy
        }
    }
}
