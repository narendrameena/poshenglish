import AppIntents
import AppKit
import PoshEnglishCore

// Siri, Spotlight and Shortcuts actions.
//
// The actions Siri knows by name take no parameters, so Siri never has to ask
// a follow-up question, and each replies in a word or two: the bar, card and
// review panel are where the detail lives. Everything runs on this Mac.

// MARK: - Actions with Siri phrases

struct PolishFocusedFieldIntent: AppIntent {
    static let title: LocalizedStringResource = "Polish What I’m Typing"
    static let description = IntentDescription(
        "Accept every PoshEnglish suggestion in the text field you are typing in."
    )

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let monitor = PoshRuntime.monitor, monitor.isRunning else {
            return .result(dialog: IntentDialog(stringLiteral: "Turn on Everywhere first."))
        }
        let count = await monitor.polishFocusedField()
        return .result(
            dialog: IntentDialog(stringLiteral: count == 0 ? "Nothing to polish." : "Polished.")
        )
    }
}

struct CheckFocusedFieldIntent: AppIntent {
    static let title: LocalizedStringResource = "Check What I’m Typing"
    static let description = IntentDescription(
        "Hear the PoshEnglish score and tone for the text field you are typing in."
    )

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let monitor = PoshRuntime.monitor, monitor.isRunning else {
            return .result(dialog: IntentDialog(stringLiteral: "Turn on Everywhere first."))
        }
        guard let reading = monitor.focusedFieldSummary() else {
            return .result(dialog: IntentDialog(stringLiteral: "Nothing to check."))
        }
        return .result(
            dialog: IntentDialog(stringLiteral: "Score \(reading.score). \(reading.tone.label).")
        )
    }
}

struct PolishClipboardIntent: AppIntent {
    static let title: LocalizedStringResource = "Polish Clipboard with PoshEnglish"
    static let description = IntentDescription(
        "Rewrite the text on the clipboard in posh, polite British English, ready to paste."
    )

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let text = NSPasteboard.general.string(forType: .string),
              !text.isEmpty, text.utf16.count <= 50_000 else {
            return .result(dialog: IntentDialog(stringLiteral: "No text on the clipboard."))
        }
        // Apple Intelligence writes short pieces; longer ones use the instant rules,
        // so Siri is never kept waiting.
        let tone = PoshSettings.shared.tone
        let polished: String
        if text.count <= 1_400 {
            polished = await RewriteEngine.rewrite(text, style: .polish, tone: tone).text
        } else {
            polished = LocalWritingAnalyser().polish(text, tone: tone)
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(polished.isEmpty ? text : polished, forType: .string)
        return .result(dialog: IntentDialog(stringLiteral: "Polished."))
    }
}

struct RewriteClipboardIntent: AppIntent {
    static let title: LocalizedStringResource = "Rewrite Clipboard in PoshEnglish"
    static let description = IntentDescription(
        "Open the Rewrite tab and rewrite the text on the clipboard in polite British English."
    )
    static let openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        PoshRuntime.showMainWindow?()
        if let text = NSPasteboard.general.string(forType: .string),
           !text.isEmpty, text.utf16.count <= 50_000 {
            PoshRuntime.mainWindow?.rewriteInChat(text)
        } else {
            PoshRuntime.mainWindow?.selectTab(1)
        }
        return .result()
    }
}

struct ReviewClipboardIntent: AppIntent {
    static let title: LocalizedStringResource = "Review Clipboard in PoshEnglish"
    static let description = IntentDescription(
        "Open the PoshEnglish draft window with the text on the clipboard, ready to review."
    )
    static let openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        if let text = NSPasteboard.general.string(forType: .string),
           !text.isEmpty, text.utf16.count <= 50_000 {
            PoshRuntime.showMainWindow?()
            PoshRuntime.mainWindow?.loadDraft(text)
        } else {
            PoshRuntime.showMainWindow?()
        }
        return .result()
    }
}

struct PausePoshEnglishIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause PoshEnglish"
    static let description = IntentDescription("Hide PoshEnglish suggestions in other apps for an hour.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        if let monitor = PoshRuntime.monitor {
            monitor.pauseForAnHour()
        } else {
            PoshSettings.shared.pause(minutes: 60)
        }
        return .result(dialog: IntentDialog(stringLiteral: "Paused."))
    }
}

struct ResumePoshEnglishIntent: AppIntent {
    static let title: LocalizedStringResource = "Resume PoshEnglish"
    static let description = IntentDescription("Show PoshEnglish suggestions in other apps again.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        if let monitor = PoshRuntime.monitor {
            monitor.resumeFromPause()
        } else {
            PoshSettings.shared.resume()
        }
        return .result(dialog: IntentDialog(stringLiteral: "Resumed."))
    }
}

// MARK: - Actions for building your own shortcuts
//
// These take text and hand text back, for use inside the Shortcuts app. They
// are listed there when PoshEnglish is built with Xcode installed.

struct PolishTextIntent: AppIntent {
    static let title: LocalizedStringResource = "Polish with PoshEnglish"
    static let description = IntentDescription(
        "Rewrite text in posh, polite British English without sending it to a server."
    )

    @Parameter(
        title: "Text",
        description: "The English text to polish."
    )
    var text: String

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        // Very long text is handed back as it came rather than tying the Mac up.
        guard text.utf16.count <= 50_000 else { return .result(value: text) }
        let outcome = await RewriteEngine.rewrite(text, style: .polish, tone: .poshPolite)
        return .result(value: outcome.text.isEmpty ? text : outcome.text)
    }
}

struct CheckWritingIntent: AppIntent {
    static let title: LocalizedStringResource = "Check Writing with PoshEnglish"
    static let description = IntentDescription(
        "Score text for correctness, clarity, poshness and courtesy without sending it to a server."
    )

    @Parameter(
        title: "Text",
        description: "The English text to check."
    )
    var text: String

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard text.utf16.count <= 50_000 else {
            return .result(value: "That is too much text to check at once.")
        }
        let analysis = LocalWritingAnalyser().analyse(
            text,
            tone: PoshSettings.shared.tone,
            options: AnalysisOptions(includeSentenceRewrites: false)
        )
        let count = analysis.suggestions.count
        let noun = count == 1 ? "suggestion" : "suggestions"
        return .result(
            value: "Score \(analysis.score.overall) out of 100. Tone: \(analysis.tone.label). \(count) \(noun)."
        )
    }
}

// MARK: - Siri phrases

struct PoshEnglishShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: PolishFocusedFieldIntent(),
            phrases: [
                "Polish this with \(.applicationName)",
                "Polish what I'm typing with \(.applicationName)",
                "Make this posh with \(.applicationName)"
            ],
            shortTitle: "Polish What I’m Typing",
            systemImageName: "wand.and.stars"
        )
        AppShortcut(
            intent: CheckFocusedFieldIntent(),
            phrases: [
                "Check this with \(.applicationName)",
                "Check what I'm typing with \(.applicationName)"
            ],
            shortTitle: "Check What I’m Typing",
            systemImageName: "checkmark.seal"
        )
        AppShortcut(
            intent: PolishClipboardIntent(),
            phrases: [
                "Polish my clipboard with \(.applicationName)",
                "Polish the clipboard with \(.applicationName)"
            ],
            shortTitle: "Polish Clipboard",
            systemImageName: "doc.on.clipboard"
        )
        AppShortcut(
            intent: RewriteClipboardIntent(),
            phrases: [
                "Rewrite my clipboard with \(.applicationName)",
                "Rewrite this politely with \(.applicationName)"
            ],
            shortTitle: "Rewrite Clipboard",
            systemImageName: "text.bubble"
        )
        AppShortcut(
            intent: ReviewClipboardIntent(),
            phrases: [
                "Review my clipboard in \(.applicationName)",
                "Open my clipboard in \(.applicationName)"
            ],
            shortTitle: "Review Clipboard",
            systemImageName: "text.magnifyingglass"
        )
        AppShortcut(
            intent: PausePoshEnglishIntent(),
            phrases: [
                "Pause \(.applicationName)"
            ],
            shortTitle: "Pause",
            systemImageName: "pause.circle"
        )
        AppShortcut(
            intent: ResumePoshEnglishIntent(),
            phrases: [
                "Resume \(.applicationName)"
            ],
            shortTitle: "Resume",
            systemImageName: "play.circle"
        )
    }
}
