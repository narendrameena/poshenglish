import Foundation

public enum WritingTone: String, CaseIterable, Identifiable, Codable, Sendable {
    case poshPolite
    case formal
    case friendly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .poshPolite: "Posh & polite"
        case .formal: "Formal"
        case .friendly: "Friendly"
        }
    }
}

public enum WritingMode: String, CaseIterable, Sendable {
    case improve
    case rephrase
    case shorten
    case friendly
    case formal
}
