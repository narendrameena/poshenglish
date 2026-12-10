import AppKit
import ApplicationServices
import PoshEnglishCore
import ServiceManagement

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var windowController: MainWindowController?
    private let systemMonitor = SystemWritingMonitor()
    private let settings = PoshSettings.shared
    private var statusItem: NSStatusItem?
    private var welcomeController: WelcomeWindowController?

    private var everywhereItem: NSMenuItem?
    private var everywhereStatusItem: NSMenuItem?
    private var pauseItem: NSMenuItem?
    private var blockItem: NSMenuItem?
    private var autoPolishItem: NSMenuItem?
    private var sentenceCheckItem: NSMenuItem?
    private var selectionHelpItem: NSMenuItem?
    private var sentenceSignsItem: NSMenuItem?
    private var glassItem: NSMenuItem?
    private var notesItem: NSMenuItem?
    private var loginItem: NSMenuItem?
    private var themeItems: [NSMenuItem] = []
    private var previewControllers: [MainWindowController] = []
    private var dictionaryItem: NSMenuItem?
    private var statsItem: NSMenuItem?
    private var toneItems: [NSMenuItem] = []
    private var categoryItems: [NSMenuItem] = []

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let arguments = CommandLine.arguments
        installMainMenu()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(themeDidChange),
            name: PoshTheme.themeChanged,
            object: nil
        )
        // The preview and the self-test are aids for whoever builds the app.
        // They only answer in a development build; an installed copy takes
        // no notice of them.
        if arguments.contains("--preview-overlays"), PoshRuntime.developmentFolder != nil {
            // Shows the bar, card, review panel and both tabs of the window
            // with sample text, then quits. In the development tree, a note
            // naming a theme shows the window in that theme instead.
            NSApp.setActivationPolicy(.accessory)
            let note = previewNote()
            if note.contains("glass") {
                // The glass look, for this preview only.
                settings.glassForNow = true
            }
            if note.contains("notes") {
                // With the reasons on show, for this preview only.
                settings.notesForNow = true
            }
            if note.contains("layout") {
                // The Rewrite tab alone, with a message of several
                // paragraphs rewritten and its layout kept.
                showLayoutPreview()
            } else if note.contains("bar") || note.contains("select") || note.contains("signs") {
                // Only the overlays, left on show to be tried by hand: the bar,
                // underlines, card and panel; or the tab and card for selected
                // words; or the P signs with a sentence's card open.
                systemMonitor.showPreview(
                    note.contains("select") ? .selection : (note.contains("signs") ? .signs : .overlays)
                )
            } else if let theme = WindowTheme.all.first(where: { $0.id == note.first }) {
                PoshTheme.select(theme, remember: false)
                showWindowPreviews(themed: true, gallery: note.contains("gallery"))
            } else {
                systemMonitor.showPreview()
                showWindowPreviews(themed: false, gallery: false)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 240) {
                NSApp.terminate(nil)
            }
            return
        }

        if let option = arguments.firstIndex(of: "--interaction-smoke-test"),
           arguments.indices.contains(option + 1),
           let folder = PoshRuntime.developmentFolder,
           URL(fileURLWithPath: arguments[option + 1]).standardizedFileURL.path
               .hasPrefix(folder.standardizedFileURL.path + "/") {
            // The self-test runs out of sight, never takes the keyboard, and
            // leaves the saved draft and settings alone. Its findings can
            // only be written inside the development folder.
            NSApp.setActivationPolicy(.accessory)
            let controller = MainWindowController(systemMonitor: systemMonitor)
            windowController = controller
            controller.window?.alphaValue = 0
            controller.window?.orderFrontRegardless()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.windowController?.performInteractionSmokeTest(
                    to: URL(fileURLWithPath: arguments[option + 1])
                )
            }
            return
        }

        windowController = MainWindowController(systemMonitor: systemMonitor)
        windowController?.window?.delegate = self
        windowController?.restoreDraft()
        systemMonitor.onStateChange = { [weak self] in
            self?.windowController?.refreshEverywhereState()
        }
        PoshRuntime.monitor = systemMonitor
        systemMonitor.onRevise = { [weak self] words in
            self?.showMainWindow()
            self?.windowController?.rewriteInChat(words)
        }
        PoshRuntime.mainWindow = windowController
        PoshRuntime.showMainWindow = { [weak self] in
            self?.showMainWindow()
        }
        installStatusItem()
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
        if UserDefaults.standard.bool(forKey: "hasSeenWelcome") {
            windowController?.showWindow(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            welcomeController = WelcomeWindowController()
            welcomeController?.onContinue = { [weak self] in
                self?.showMainWindow()
            }
            welcomeController?.showWindow(nil)
            NSApp.activate(ignoringOtherApps: true)
        }

        // Everywhere mode comes back by itself if it was on last time and
        // macOS still trusts PoshEnglish with Accessibility access.
        if settings.everywhereEnabled {
            if AXIsProcessTrusted() {
                systemMonitor.start()
            } else {
                // After an update macOS wants PoshEnglish allowed again. Wait
                // for that quietly; the button in the window says what to do.
                systemMonitor.waitForPermission()
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        windowController?.saveDraftNow()
        systemMonitor.stop()
    }

    // MARK: - Menu bar of the app itself

    /// The standard menus. Without an Edit menu, ⌘C, ⌘V, ⌘Z and dictation
    /// would not work in the window.
    private func installMainMenu() {
        let main = NSMenu()

        let app = NSMenu()
        app.addItem(
            withTitle: "About PoshEnglish",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        )
        app.addItem(.separator())
        app.addItem(withTitle: "Hide PoshEnglish", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = app.addItem(
            withTitle: "Hide Others",
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        others.keyEquivalentModifierMask = [.command, .option]
        app.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit PoshEnglish", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let view = NSMenu(title: "View")
        view.addItem(withTitle: "Draft", action: #selector(MainWindowController.showDraftTab(_:)), keyEquivalent: "1")
        view.addItem(withTitle: "Rewrite", action: #selector(MainWindowController.showRewriteTab(_:)), keyEquivalent: "2")
        view.addItem(.separator())
        view.addItem(
            withTitle: "Show or Hide Review Panel",
            action: #selector(MainWindowController.toggleSidePanel),
            keyEquivalent: "0"
        )
        view.addItem(.separator())
        let themes = NSMenu(title: "Theme")
        themeItems = WindowTheme.all.enumerated().map { index, theme in
            let item = NSMenuItem(title: theme.name, action: #selector(chooseTheme(_:)), keyEquivalent: "")
            item.tag = index
            item.target = self
            item.state = theme.id == PoshTheme.theme.id ? .on : .off
            themes.addItem(item)
            return item
        }
        let themeItem = NSMenuItem(title: "Theme", action: nil, keyEquivalent: "")
        themeItem.submenu = themes
        view.addItem(themeItem)

        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Minimise", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        for menu in [app, edit, view, window] {
            let item = NSMenuItem()
            item.submenu = menu
            main.addItem(item)
        }
        NSApp.mainMenu = main
        NSApp.windowsMenu = window
    }

    @objc private func chooseTheme(_ sender: NSMenuItem) {
        guard WindowTheme.all.indices.contains(sender.tag) else { return }
        PoshTheme.select(WindowTheme.all[sender.tag])
    }

    @objc private func themeDidChange() {
        for item in themeItems where WindowTheme.all.indices.contains(item.tag) {
            item.state = WindowTheme.all[item.tag].id == PoshTheme.theme.id ? .on : .off
        }
    }

    /// In the development tree only: the words of `.runner/preview-theme.txt`,
    /// which name a theme to preview, `bar` for the overlays alone,
    /// `select` for the tab and card that go with selected words, `signs`
    /// for the P signs at the start of sentences, or `layout` for the
    /// Rewrite tab keeping the layout of a message; `glass` beside any of
    /// these shows them in the glass look, and `notes` with the reasons on
    /// show.
    private func previewNote() -> [String] {
        guard let file = PoshRuntime.developmentFolder?.appendingPathComponent("preview-theme.txt"),
              let data = try? Data(contentsOf: file), data.count <= 200,
              let text = String(data: data, encoding: .utf8) else { return [] }
        return text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// For checking that a text keeps its layout: the Rewrite tab with a
    /// message of several paragraphs and an indented list rewritten, and a
    /// long paragraph waiting in the message box.
    private func showLayoutPreview() {
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let chat = MainWindowController(systemMonitor: systemMonitor)
        chat.window?.setFrameOrigin(NSPoint(x: visible.minX + 130, y: visible.minY + 110))
        chat.window?.orderFront(nil)
        chat.previewLayout()
        previewControllers.append(chat)
    }

    /// For checking the look: the Draft tab (in dark and light, or in the
    /// chosen theme) and the Rewrite tab at work, each with sample text.
    private func showWindowPreviews(themed: Bool, gallery: Bool) {
        let sample = """
        Send me the favorite report in order to finish it today. i want it asap, thanks.

        i has went to the shop yesterday and buyed some pencils. She dont like the tea.
        """
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let names: [NSAppearance.Name] = themed ? [.aqua] : [.darkAqua, .aqua]
        for (index, name) in names.enumerated() {
            let controller = MainWindowController(systemMonitor: systemMonitor)
            if !themed {
                controller.window?.appearance = NSAppearance(named: name)
            }
            controller.window?.setFrameOrigin(NSPoint(
                x: visible.minX + 30 + CGFloat(index) * 50,
                y: visible.minY + 30 + CGFloat(index) * 40
            ))
            controller.loadDraft(sample)
            controller.window?.orderFront(nil)
            previewControllers.append(controller)
        }
        let chat = MainWindowController(systemMonitor: systemMonitor)
        chat.window?.setFrameOrigin(NSPoint(x: visible.minX + 130, y: visible.minY + 110))
        chat.window?.orderFront(nil)
        chat.rewriteInChat("hey send me the report asap becuase i need it for the meeting tomorow. also tell john his slides was not good enough")
        previewControllers.append(chat)
        if themed {
            if gallery {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                    self?.previewControllers.first?.previewThemeGallery()
                }
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.previewControllers.first?.previewSentenceCard()
        }
        // After a while the bar, card and panel step aside, leaving the windows in clear view.
        DispatchQueue.main.asyncAfter(deadline: .now() + 22) { [weak self] in
            self?.systemMonitor.stop()
        }
    }

    func windowWillClose(_ notification: Notification) {
        windowController?.window?.orderOut(nil)
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationShouldHandleReopen(
        _ sender: NSApplication,
        hasVisibleWindows flag: Bool
    ) -> Bool {
        showMainWindow()
        return true
    }

    // MARK: - Services menu

    /// "Polish with PoshEnglish" in the Services and right-click menus of other
    /// apps: rewrites the selected text in place.
    @objc func polishSelection(
        _ pasteboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString>
    ) {
        guard let text = pasteboard.string(forType: .string),
              !text.isEmpty, text.utf16.count <= 50_000 else {
            error.pointee = "Select some text for PoshEnglish to polish."
            return
        }
        let polished = LocalWritingAnalyser().polish(
            text,
            tone: settings.tone,
            ignoredWords: settings.ignoredWords
        )
        pasteboard.clearContents()
        pasteboard.setString(polished, forType: .string)
    }

    // MARK: - Menu bar

    private func installStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem?.button?.image = PoshGlyph.menuBarImage()
        statusItem?.button?.toolTip = "PoshEnglish"
        statusItem?.button?.appearsDisabled = false

        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(withTitle: "Open PoshEnglish", action: #selector(showMainWindow), keyEquivalent: "o")
        menu.addItem(.separator())

        let everywhere = NSMenuItem(
            title: "Everywhere",
            action: #selector(toggleSystemWide),
            keyEquivalent: "e"
        )
        menu.addItem(everywhere)
        everywhereItem = everywhere

        // What Everywhere is doing just now, or why nothing is showing.
        let status = NSMenuItem(title: "Off", action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        everywhereStatusItem = status

        let pause = NSMenuItem(title: "Pause for 1 Hour", action: #selector(togglePause), keyEquivalent: "")
        menu.addItem(pause)
        pauseItem = pause

        let block = NSMenuItem(title: "Don’t Check in This App", action: #selector(toggleBlockedApp(_:)), keyEquivalent: "")
        menu.addItem(block)
        blockItem = block
        menu.addItem(.separator())

        let goal = NSMenuItem(title: "Writing Goal", action: nil, keyEquivalent: "")
        let goalMenu = NSMenu()
        toneItems = WritingTone.allCases.enumerated().map { index, tone in
            let item = NSMenuItem(title: tone.displayName, action: #selector(selectTone(_:)), keyEquivalent: "")
            item.tag = index
            item.target = self
            goalMenu.addItem(item)
            return item
        }
        goal.submenu = goalMenu
        menu.addItem(goal)

        let types = NSMenuItem(title: "Suggestion Types", action: nil, keyEquivalent: "")
        let typesMenu = NSMenu()
        categoryItems = WritingSuggestion.Category.allCases.enumerated().map { index, category in
            let item = NSMenuItem(title: category.displayName, action: #selector(toggleCategory(_:)), keyEquivalent: "")
            item.tag = index
            item.target = self
            typesMenu.addItem(item)
            return item
        }
        types.submenu = typesMenu
        menu.addItem(types)

        let autoPolish = NSMenuItem(
            title: "Auto-Polish Sentences in the Draft Window",
            action: #selector(toggleAutoPolish),
            keyEquivalent: ""
        )
        menu.addItem(autoPolish)
        autoPolishItem = autoPolish

        let sentenceCheck = NSMenuItem(
            title: "Check Sentences with Apple Intelligence",
            action: #selector(toggleSentenceCheck),
            keyEquivalent: ""
        )
        sentenceCheck.toolTip = "Proofreads each finished sentence on this Mac with the model behind Siri."
        menu.addItem(sentenceCheck)
        sentenceCheckItem = sentenceCheck

        let selectionHelp = NSMenuItem(
            title: "Offer Rewrites Beside Selected Text",
            action: #selector(toggleSelectionHelp),
            keyEquivalent: ""
        )
        selectionHelp.toolTip = "Select a few words and a small tab appears beside them. Click it to improve, rephrase or translate them."
        menu.addItem(selectionHelp)
        selectionHelpItem = selectionHelp

        let sentenceSigns = NSMenuItem(
            title: "Mark Sentences with a Small P",
            action: #selector(toggleSentenceSigns),
            keyEquivalent: ""
        )
        sentenceSigns.toolTip = "A small P sits at the start of each sentence with suggestions. Click it to see the sentence put right."
        menu.addItem(sentenceSigns)
        sentenceSignsItem = sentenceSigns

        let glass = NSMenuItem(
            title: "Glass Look for Pop-Ups",
            action: #selector(toggleGlassPopUps),
            keyEquivalent: ""
        )
        glass.toolTip = "Off: clean light cards. On: frosted glass that follows light and dark mode."
        menu.addItem(glass)
        glassItem = glass

        let notes = NSMenuItem(
            title: "Show Reasons in Pop-Ups",
            action: #selector(togglePopUpNotes),
            keyEquivalent: ""
        )
        notes.toolTip = "Off: a pop-up shows the suggestion and little else. On: it also says why, and the list shows its scores."
        menu.addItem(notes)
        notesItem = notes

        let dictionary = NSMenuItem(title: "Clear Personal Dictionary", action: #selector(clearDictionary), keyEquivalent: "")
        menu.addItem(dictionary)
        dictionaryItem = dictionary

        let login = NSMenuItem(title: "Open at Login", action: #selector(toggleOpenAtLogin), keyEquivalent: "")
        menu.addItem(login)
        loginItem = login
        menu.addItem(.separator())

        let stats = NSMenuItem(title: "No suggestions accepted yet", action: nil, keyEquivalent: "")
        stats.isEnabled = false
        menu.addItem(stats)
        statsItem = stats
        menu.addItem(.separator())

        menu.addItem(withTitle: "Quit PoshEnglish", action: #selector(quit), keyEquivalent: "q")
        menu.items.forEach { item in
            if item.action != nil {
                item.target = self
            }
        }
        statusItem?.menu = menu
        refreshMenu()
    }

    private func refreshMenu() {
        if systemMonitor.isWaitingForPermission {
            everywhereItem?.title = "Everywhere: Waiting for Accessibility Permission…"
        } else {
            everywhereItem?.title = systemMonitor.isRunning ? "Everywhere: On" : "Everywhere: Off"
        }
        everywhereItem?.state = systemMonitor.isRunning ? .on : .off
        everywhereStatusItem?.title = systemMonitor.statusLine
        everywhereStatusItem?.isHidden = !systemMonitor.isRunning && !systemMonitor.isWaitingForPermission

        if settings.isPaused, let until = settings.pausedUntil {
            let formatter = DateFormatter()
            formatter.timeStyle = .short
            formatter.dateStyle = .none
            pauseItem?.title = "Resume Now (paused until \(formatter.string(from: until)))"
        } else {
            pauseItem?.title = "Pause for 1 Hour"
        }

        if let app = NSWorkspace.shared.frontmostApplication,
           app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
           let bundleID = app.bundleIdentifier {
            let name = app.localizedName ?? "This App"
            blockItem?.title = "Don’t Check in \(name)"
            blockItem?.representedObject = bundleID
            blockItem?.state = settings.isBlocked(bundleID) ? .on : .off
            blockItem?.isHidden = false
        } else {
            blockItem?.isHidden = true
        }

        let selected = WritingTone.allCases.firstIndex(of: settings.tone) ?? 0
        for item in toneItems {
            item.state = item.tag == selected ? .on : .off
        }
        autoPolishItem?.state = settings.autoPolish ? .on : .off
        sentenceCheckItem?.state = settings.sentenceCheck ? .on : .off
        sentenceCheckItem?.isHidden = !AppleIntelligence.isAvailable
        selectionHelpItem?.state = settings.selectionHelp ? .on : .off
        sentenceSignsItem?.state = settings.sentenceSigns ? .on : .off
        glassItem?.state = settings.glassPopUps ? .on : .off
        notesItem?.state = settings.popUpNotes ? .on : .off
        loginItem?.state = SMAppService.mainApp.status == .enabled ? .on : .off
        let disabled = settings.disabledCategories
        for item in categoryItems where WritingSuggestion.Category.allCases.indices.contains(item.tag) {
            item.state = disabled.contains(WritingSuggestion.Category.allCases[item.tag]) ? .off : .on
        }

        let words = settings.ignoredWords.count
        dictionaryItem?.title = words == 0
            ? "Personal Dictionary Is Empty"
            : "Clear Personal Dictionary (\(words) \(words == 1 ? "word" : "words"))"
        dictionaryItem?.isEnabled = words > 0

        let accepted = settings.acceptedCount
        statsItem?.title = accepted == 0
            ? "No suggestions accepted yet"
            : "\(accepted) \(accepted == 1 ? "suggestion" : "suggestions") accepted so far"
    }

    @objc private func showMainWindow() {
        NSApp.setActivationPolicy(.regular)
        windowController?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func toggleSystemWide() {
        if systemMonitor.isRunning {
            systemMonitor.stop()
        } else {
            systemMonitor.start()
        }
        settings.everywhereEnabled = systemMonitor.isRunning || systemMonitor.isWaitingForPermission
        refreshMenu()
    }

    @objc private func togglePause() {
        if settings.isPaused {
            systemMonitor.resumeFromPause()
        } else {
            systemMonitor.pauseForAnHour()
        }
        refreshMenu()
    }

    @objc private func toggleBlockedApp(_ sender: NSMenuItem) {
        guard let bundleID = sender.representedObject as? String else { return }
        settings.toggleBlocked(bundleID)
        refreshMenu()
    }

    @objc private func selectTone(_ sender: NSMenuItem) {
        guard WritingTone.allCases.indices.contains(sender.tag) else { return }
        settings.tone = WritingTone.allCases[sender.tag]
        systemMonitor.reanalyse()
        windowController?.refreshAnalysis()
        refreshMenu()
    }

    @objc private func toggleCategory(_ sender: NSMenuItem) {
        guard WritingSuggestion.Category.allCases.indices.contains(sender.tag) else { return }
        settings.toggleCategory(WritingSuggestion.Category.allCases[sender.tag])
        systemMonitor.reanalyse()
        windowController?.refreshAnalysis()
        refreshMenu()
    }

    @objc private func toggleAutoPolish() {
        settings.autoPolish.toggle()
        refreshMenu()
    }

    @objc private func toggleSentenceCheck() {
        settings.sentenceCheck.toggle()
        systemMonitor.reanalyse()
        windowController?.refreshAnalysis()
        refreshMenu()
    }

    @objc private func toggleSelectionHelp() {
        settings.selectionHelp.toggle()
        systemMonitor.reanalyse()
        refreshMenu()
    }

    @objc private func toggleSentenceSigns() {
        settings.sentenceSigns.toggle()
        systemMonitor.reanalyse()
        refreshMenu()
    }

    @objc private func toggleGlassPopUps() {
        settings.glassPopUps.toggle()
        refreshMenu()
    }

    @objc private func togglePopUpNotes() {
        settings.popUpNotes.toggle()
        systemMonitor.reanalyse()
        refreshMenu()
    }

    /// Off unless you switch it on: starts PoshEnglish when you log in.
    @objc private func toggleOpenAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Open at Login could not be changed"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
        refreshMenu()
    }

    @objc private func clearDictionary() {
        settings.ignoredWords = []
        systemMonitor.reanalyse()
        refreshMenu()
    }

    @objc private func quit() {
        systemMonitor.stop()
        NSApp.terminate(nil)
    }
}

extension AppDelegate: NSWindowDelegate {}

extension AppDelegate: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        refreshMenu()
    }
}
