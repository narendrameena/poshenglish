import AppKit
import PoshEnglishCore

/// Preferences that persist between launches. Everything stays on this Mac.
@MainActor
final class PoshSettings {
    static let shared = PoshSettings()

    private let defaults = UserDefaults.standard

    private init() {}

    /// The writing goal used for every suggestion.
    var tone: WritingTone {
        get { WritingTone(rawValue: defaults.string(forKey: "tone") ?? "") ?? .poshPolite }
        set { defaults.set(newValue.rawValue, forKey: "tone") }
    }

    /// The personal dictionary: words that are never flagged.
    var ignoredWords: Set<String> {
        get { Set(defaults.stringArray(forKey: "ignoredWords") ?? []) }
        set { defaults.set(newValue.sorted(), forKey: "ignoredWords") }
    }

    func ignore(word: String) {
        let cleaned = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleaned.isEmpty else { return }
        var words = ignoredWords
        words.insert(cleaned)
        ignoredWords = words
    }

    /// Apps in which PoshEnglish stays out of the way.
    var blockedBundleIDs: Set<String> {
        get { Set(defaults.stringArray(forKey: "blockedBundleIDs") ?? []) }
        set { defaults.set(newValue.sorted(), forKey: "blockedBundleIDs") }
    }

    /// Suggestion groups the reader has switched off.
    var disabledCategories: Set<WritingSuggestion.Category> {
        get {
            Set((defaults.stringArray(forKey: "disabledCategories") ?? [])
                .compactMap(WritingSuggestion.Category.init(rawValue:)))
        }
        set { defaults.set(newValue.map(\.rawValue).sorted(), forKey: "disabledCategories") }
    }

    func toggleCategory(_ category: WritingSuggestion.Category) {
        var disabled = disabledCategories
        if disabled.contains(category) {
            disabled.remove(category)
        } else {
            disabled.insert(category)
        }
        disabledCategories = disabled
    }

    func isBlocked(_ bundleID: String) -> Bool {
        blockedBundleIDs.contains(bundleID)
    }

    func toggleBlocked(_ bundleID: String) {
        var blocked = blockedBundleIDs
        if blocked.contains(bundleID) {
            blocked.remove(bundleID)
        } else {
            blocked.insert(bundleID)
        }
        blockedBundleIDs = blocked
    }

    var pausedUntil: Date? {
        get { defaults.object(forKey: "pausedUntil") as? Date }
        set {
            if let newValue {
                defaults.set(newValue, forKey: "pausedUntil")
            } else {
                defaults.removeObject(forKey: "pausedUntil")
            }
        }
    }

    var isPaused: Bool {
        guard let pausedUntil else { return false }
        return pausedUntil > Date()
    }

    func pause(minutes: Int) {
        pausedUntil = Date().addingTimeInterval(TimeInterval(minutes * 60))
    }

    func resume() {
        pausedUntil = nil
    }

    /// When on, the draft window rewrites finished sentences by itself.
    var autoPolish: Bool {
        get { defaults.bool(forKey: "autoPolish") }
        set { defaults.set(newValue, forKey: "autoPolish") }
    }

    /// When on, finished sentences are proofread by Apple Intelligence on this Mac.
    var sentenceCheck: Bool {
        get { defaults.object(forKey: "sentenceCheck") == nil ? true : defaults.bool(forKey: "sentenceCheck") }
        set { defaults.set(newValue, forKey: "sentenceCheck") }
    }

    /// When on, a small tab beside selected words opens the rewrite card.
    var selectionHelp: Bool {
        get { defaults.object(forKey: "selectionHelp") == nil ? true : defaults.bool(forKey: "selectionHelp") }
        set { defaults.set(newValue, forKey: "selectionHelp") }
    }

    /// When on, a small P sits at the start of each sentence with
    /// suggestions in another app. A click on it shows the sentence put right.
    var sentenceSigns: Bool {
        get {
            signsForNow
                ?? (defaults.object(forKey: "sentenceSigns") == nil ? true : defaults.bool(forKey: "sentenceSigns"))
        }
        set { defaults.set(newValue, forKey: "sentenceSigns") }
    }

    /// For the self-test: the signs on or off without saving that as the choice.
    var signsForNow: Bool?

    /// How the bar, cards and panel look: solid light cards unless this is on,
    /// when they are frosted glass.
    var glassPopUps: Bool {
        get { glassForNow ?? defaults.bool(forKey: "glassPopUps") }
        set {
            defaults.set(newValue, forKey: "glassPopUps")
            NotificationCenter.default.post(name: PoshTheme.popUpStyleChanged, object: nil)
        }
    }

    /// For previews: a look to show without saving it as the choice.
    var glassForNow: Bool? {
        didSet {
            NotificationCenter.default.post(name: PoshTheme.popUpStyleChanged, object: nil)
        }
    }

    /// Whether pop-ups say why as well as what: the reason under a
    /// suggestion, where a rewrite came from, and the four scores in the
    /// list. Off unless switched on, so that a pop-up shows the suggestion
    /// and little else.
    var popUpNotes: Bool {
        get { notesForNow ?? defaults.bool(forKey: "popUpNotes") }
        set { defaults.set(newValue, forKey: "popUpNotes") }
    }

    /// For previews: the reasons shown without saving that as the choice.
    var notesForNow: Bool?

    /// Remembers whether Everywhere mode was on, so it returns after a restart.
    var everywhereEnabled: Bool {
        get { defaults.bool(forKey: "everywhereEnabled") }
        set { defaults.set(newValue, forKey: "everywhereEnabled") }
    }

    var acceptedCount: Int {
        get { defaults.integer(forKey: "acceptedCount") }
        set { defaults.set(newValue, forKey: "acceptedCount") }
    }

    func recordAccepted(_ count: Int = 1) {
        acceptedCount += count
    }
}
