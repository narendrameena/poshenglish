import AppKit
import ApplicationServices
import Carbon
import PoshEnglishCore
import Translation

/// Watches the focused text field in other apps and offers suggestions there:
/// soft underlines, a floating glass bar, a hover card and a review panel.
///
/// Privacy and safety rules, all enforced in this file:
/// - Password fields, secure input, password managers, terminals, search
///   fields and fields labelled as codes or secrets are never read.
/// - Text is held in memory only while its field has focus. Nothing is logged
///   or written to disk.
/// - Text is changed only when you accept a suggestion, and only after
///   confirming the field still holds exactly the text that was checked.
@MainActor
final class SystemWritingMonitor {
    private enum ReplaceOutcome {
        case applied
        case appliedButChanged
        case failed
    }

    private(set) var isRunning = false
    /// True while Everywhere has been asked for but macOS has not yet been
    /// told to allow it. It starts by itself as soon as it is allowed.
    private(set) var isWaitingForPermission = false
    var onStateChange: (() -> Void)?
    private var permissionTimer: Timer?
    /// A line for the menu saying what Everywhere is doing just now, or why
    /// nothing is showing.
    var statusLine: String {
        if isWaitingForPermission {
            return "Waiting for Accessibility permission"
        }
        guard isRunning else { return "Off" }
        return statusNote
    }
    private var statusNote = "Ready: click in a text field in another app"
    private var currentAppName = ""
    private var currentBundleID = ""
    /// The part of the screen the text field shows through: its scroll area,
    /// or failing that its window.
    private var currentViewport: AXUIElement?

    private let analyser = LocalWritingAnalyser()
    private let settings = PoshSettings.shared
    private let widget = FloatingWidgetController()
    private let reviewPanel = ReviewPanelController()
    private let underlines = UnderlineOverlay()
    /// The small tab beside selected words, and the rewrite card it opens.
    private let selectionAssist = SelectionAssist()
    /// The selected words the tab is being offered for.
    private var assistedSelection: NSRange?
    /// A new selection is looked at twice before the tab appears.
    private var selectionRest: NSRange?
    private var mouseUpMonitor: Any?
    /// Opens the Rewrite tab of the window with the selected words.
    var onRevise: ((String) -> Void)?

    // Scheduling
    private var timer: Timer?
    private var activationObserver: NSObjectProtocol?
    private var lastActivity = Date.distantPast
    private var isApplying = false

    // The field being checked
    private var currentPID: pid_t = 0
    private var currentText = ""
    private var pendingText: String?
    private var currentElement: AXUIElement?
    private var currentRole = ""
    private var currentIsWeb = false
    private var elementSupportsBounds = false
    private var lastElementFrame: CGRect?
    private var lastFocused: AXUIElement?
    private var lastFocusedTarget: AXUIElement?
    private var currentAnalysis: WritingAnalysis?
    private var currentSuggestions: [WritingSuggestion] = []
    /// Whole-sentence rewrites, offered inside the card of each phrase they cover.
    private var sentenceRewrites: [WritingSuggestion] = []
    private var issueRects: [(UUID, CGRect)] = []
    private var lastProbe: CGRect?
    private var needsReanalysis = false
    private var dismissedKeys = Set<Int>()
    private var preparedPIDs = Set<pid_t>()
    private var webEnginePIDs: [pid_t: Bool] = [:]

    // Whole-message rewrites and translations shown at the top of the review panel
    private var aiAvailable = false
    private var rewriteBusy = false
    private var featuredOffers: [WritingSuggestion] = []
    private var featuredIndex = 0
    private var featuredNote = ""
    private var featuredRequest = 0

    // Clipboard borrowed while pasting replacements
    private var clipboardSnapshot: PasteReplacer.Snapshot?
    private var clipboardBorrowed = false
    /// The clipboard's change count as PoshEnglish left it, so that a newer
    /// copy of yours is never overwritten when the clipboard is put back.
    private var clipboardChangeCount: Int?
    /// True once the field in focus has passed the checks for prose and
    /// privacy. Until then nothing is offered for it, selections included.
    private var fieldIsChecked = false
    /// A field holding more text than is ever checked. Its text is not
    /// fetched again until it has shrunk.
    private var oversizedElement: AXUIElement?

    // Suggestion card
    private let card = SuggestionCardPanel()
    private var hoveredSuggestionID: UUID?
    private var hidePopupTimer: Timer?

    // Whole-sentence corrections from Apple Intelligence
    private let coach = SentenceCoach()
    /// A correction that arrived while a card or the panel was open waits until it closes.
    private var coachHasNews = false
    /// Where the cursor was when a misspelt word was still being typed.
    private var deferredCaret: Int?
    /// The suggestion whose card is open; its words are highlighted.
    private var litSuggestionID: UUID?
    /// Clicking into an underlined word opens its card. These track where the
    /// cursor is resting, whether it has moved since the last check, and the
    /// card it opened.
    private var caretRest: (location: Int, ticks: Int)?
    private var caretArmed = false
    private var caretPinnedID: UUID?

    private let longestCheckedText = 12_000
    private let mostSuggestions = 30
    private let permittedRoles: Set<String> = ["AXTextArea", "AXTextField", "AXComboBox"]
    private let excludedBundleIdentifiers: Set<String> = [
        // Password managers and authenticators
        "com.apple.KeychainAccess", "com.apple.keychainaccess", "com.apple.Passwords",
        "com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop",
        "com.lastpass.LastPass", "com.dashlane.Dashlane", "org.keepassxc.keepassxc",
        "in.sinew.Enpass-Desktop", "com.okta.mobile", "com.apple.SecurityAgent",
        "com.apple.loginwindow", "me.proton.pass.electron", "com.nordpass.macos.NordPass",
        "com.callpod.keepermac.lite", "com.siber.roboform", "com.outercorner.Secrets",
        "com.markmcguill.strongbox.mac", "com.keepassium.mac", "com.authy.authy-mac",
        "com.yubico.yubioath", "com.microsoft.azureauthenticator",
        // Terminals
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable",
        "net.kovidgoyal.kitty", "org.alacritty", "com.mitchellh.ghostty",
        "co.zeit.hyper", "com.github.wez.wezterm", "com.termius-dmg.mac"
    ]
    private let chromiumBrowsers: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary",
        "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser.Browser",
        "com.vivaldi.Vivaldi", "com.operasoftware.Opera", "org.chromium.Chromium"
    ]
    private let webFrameworks = [
        "Electron Framework.framework",
        "Chromium Embedded Framework.framework",
        "MSWebView2.framework"
    ]
    private let sensitiveWords: Set<String> = [
        "password", "passcode", "passphrase", "pin", "otp", "cvv", "cvc", "ssn",
        "secret", "token", "iban", "pwd"
    ]
    private let sensitivePhrases = [
        "card number", "security code", "verification code", "api key", "one-time",
        "one time code", "recovery code", "social security", "sort code", "account number"
    ]

    init() {
        widget.onClick = { [weak self] in
            self?.toggleReviewPanel()
        }
        widget.onRewrite = { [weak self] style in
            guard let self else { return }
            if !self.reviewPanel.isVisible {
                self.toggleReviewPanel()
            }
            self.rewriteWholeMessage(style)
        }
        widget.onTranslate = { [weak self] name, identifier in
            guard let self else { return }
            if !self.reviewPanel.isVisible {
                self.toggleReviewPanel()
            }
            self.translateWholeMessage(to: name, identifier: identifier)
        }
        widget.onPause = { [weak self] in
            self?.pauseForAnHour()
        }
        widget.onBlockApp = { [weak self] in
            guard let self, !self.currentBundleID.isEmpty else { return }
            self.settings.toggleBlocked(self.currentBundleID)
            self.noteActivity()
        }
        reviewPanel.onAccept = { [weak self] suggestion in
            self?.accept([suggestion])
        }
        reviewPanel.onDismiss = { [weak self] suggestion in
            self?.dismiss(suggestion)
        }
        reviewPanel.onAcceptAll = { [weak self] in
            guard let self else { return }
            self.accept(self.currentSuggestions)
        }
        reviewPanel.onPause = { [weak self] in
            self?.pauseForAnHour()
        }
        reviewPanel.onRewrite = { [weak self] style in
            self?.rewriteWholeMessage(style)
        }
        reviewPanel.onTranslate = { [weak self] name, identifier in
            self?.translateWholeMessage(to: name, identifier: identifier)
        }
        reviewPanel.onNextFeatured = { [weak self] in
            guard let self, self.featuredOffers.count > 1 else { return }
            self.featuredIndex = (self.featuredIndex + 1) % self.featuredOffers.count
            self.refreshReviewPanel()
        }
        card.onAccept = { [weak self] suggestion in
            self?.accept([suggestion])
        }
        card.onDismiss = { [weak self] suggestion in
            self?.dismiss(suggestion)
        }
        card.onAddToDictionary = { [weak self] suggestion in
            guard let self else { return }
            self.settings.ignore(word: self.originalSnippet(for: suggestion, shorten: false))
            self.dismissPopup()
            self.reanalyse()
        }
        card.onMuteCategory = { [weak self] category in
            guard let self else { return }
            self.settings.toggleCategory(category)
            self.reanalyse()
        }
        card.sentenceProvider = { [weak self] suggestion in
            guard let self else { return nil }
            let range = TextRanges.sentence(around: suggestion.range, in: self.currentText)
            guard range.length > 0 else { return nil }
            return ((self.currentText as NSString).substring(with: range), range)
        }
        coach.onUpdate = { [weak self] in
            guard let self else { return }
            self.coachHasNews = true
            self.noteActivity()
        }
        coach.onBusyChange = { [weak self] busy in
            self?.widget.isChecking = busy
        }
        selectionAssist.onAccept = { [weak self] wording in
            guard let self, let range = self.assistedSelection else { return }
            self.assistedSelection = nil
            self.selectionRest = nil
            self.accept([WritingSuggestion(
                range: range,
                title: "Rewrite",
                explanation: "",
                replacement: wording,
                kind: .sentence
            )])
        }
        selectionAssist.onRevise = { [weak self] words in
            self?.onRevise?(words)
        }
        // One card at a time: the card for a single word makes way.
        selectionAssist.onOpen = { [weak self] in
            self?.dismissPopup()
        }
        card.onSeeAll = { [weak self] in
            guard let self, !self.reviewPanel.isVisible else { return }
            self.toggleReviewPanel()
        }
    }

    // MARK: - Lifecycle

    func start() {
        guard !isRunning else { return }
        guard AXIsProcessTrusted() else {
            waitForPermission()
            let alert = NSAlert()
            alert.messageText = "Allow PoshEnglish to work in other apps"
            alert.informativeText = """
            Open Settings and switch PoshEnglish on under Privacy & Security → Accessibility. \
            Everywhere starts by itself as soon as it is allowed.

            Already switched on there, yet this keeps appearing? That switch belongs to an older copy \
            of the app. Choose Reset Permission, then switch PoshEnglish on again.
            """
            alert.addButton(withTitle: "Open Settings")
            alert.addButton(withTitle: "Reset Permission")
            alert.addButton(withTitle: "Not Now")
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                openAccessibilitySettings()
            case .alertSecondButtonReturn:
                resetPermission()
            default:
                break
            }
            return
        }
        permissionTimer?.invalidate()
        permissionTimer = nil
        isWaitingForPermission = false
        isRunning = true
        aiAvailable = AppleIntelligence.isAvailable
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.noteActivity() }
        }
        // Letting go of the mouse is when a selection is finished, so look
        // then rather than waiting for the next regular look. Only the fact
        // of the click is used, never where it was.
        mouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            Task { @MainActor in self?.schedule(after: 0.12) }
        }
        noteActivity()
        onStateChange?()
    }

    private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Clears PoshEnglish's own, out-of-date entry in the Accessibility list
    /// and asks macOS afresh, so that it is listed again ready to switch on.
    /// Only PoshEnglish's entry is touched.
    private func resetPermission() {
        let reset = Process()
        reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        reset.arguments = ["reset", "Accessibility", Bundle.main.bundleIdentifier ?? "com.poshenglish.macos"]
        reset.standardOutput = FileHandle.nullDevice
        reset.standardError = FileHandle.nullDevice
        do {
            try reset.run()
            reset.waitUntilExit()
        } catch {
            // Without tccutil the list can still be put right by hand.
        }
        // macOS shows its own request and lists PoshEnglish again, switched off.
        let ask = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(ask)
        openAccessibilitySettings()
    }

    /// Waits quietly for Accessibility access and starts as soon as it is given.
    func waitForPermission() {
        guard !isRunning, !isWaitingForPermission else { return }
        isWaitingForPermission = true
        let check = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isWaitingForPermission, AXIsProcessTrusted() else { return }
                self.start()
            }
        }
        check.tolerance = 0.5
        permissionTimer = check
        onStateChange?()
    }

    func stop() {
        isRunning = false
        isWaitingForPermission = false
        permissionTimer?.invalidate()
        permissionTimer = nil
        timer?.invalidate()
        timer = nil
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
            self.activationObserver = nil
        }
        if let mouseUpMonitor {
            NSEvent.removeMonitor(mouseUpMonitor)
            self.mouseUpMonitor = nil
        }
        hideOverlays()
        onStateChange?()
    }

    /// Hides everything for an hour; checking resumes by itself afterwards.
    func pauseForAnHour() {
        settings.pause(minutes: 60)
        hideOverlays()
        onStateChange?()
    }

    func resumeFromPause() {
        settings.resume()
        noteActivity()
        onStateChange?()
    }

    /// Re-checks the current text after a setting that affects suggestions changes.
    func reanalyse() {
        needsReanalysis = true
        noteActivity()
    }

    /// Accepts every suggestion in the field that has focus. Used by Siri.
    func polishFocusedField() async -> Int {
        guard isRunning, !settings.isPaused, !isApplying else { return 0 }
        scan()
        if pendingText != nil {
            needsReanalysis = true
            scan()
        }
        guard let task = accept(currentSuggestions) else { return 0 }
        return await task.value
    }

    /// A reading of the field that has focus. Used by Siri.
    func focusedFieldSummary() -> (score: Int, tone: DetectedTone, suggestions: Int)? {
        guard isRunning, !settings.isPaused, !isApplying else { return nil }
        scan()
        if pendingText != nil {
            needsReanalysis = true
            scan()
        }
        guard let analysis = currentAnalysis else { return nil }
        return (analysis.score.overall, analysis.tone, currentSuggestions.count)
    }

    // MARK: - Scheduling

    private func noteActivity() {
        lastActivity = Date()
        schedule(after: 0.05)
    }

    private func schedule(after interval: TimeInterval) {
        timer?.invalidate()
        guard isRunning else { return }
        let next = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        next.tolerance = interval * 0.2
        timer = next
    }

    private func tick() {
        guard isRunning else { return }
        scan()
        schedule(after: nextInterval())
    }

    /// Checks quickly while you are typing or pointing at a suggestion, and
    /// slows right down when nothing is happening.
    private func nextInterval() -> TimeInterval {
        if isApplying || card.isVisible || reviewPanel.isVisible || selectionAssist.isVisible {
            return 0.25
        }
        if Date().timeIntervalSince(lastActivity) < 4 {
            return 0.25
        }
        if !currentSuggestions.isEmpty {
            if let frame = lastElementFrame,
               frame.insetBy(dx: -24, dy: -24).contains(NSEvent.mouseLocation) {
                return 0.25
            }
            return 0.6
        }
        return 1.0
    }

    // MARK: - Scanning

    /// Hides everything and notes why, for the menu.
    private func rest(_ reason: String) {
        statusNote = reason
        hideOverlays()
    }

    private func scan() {
        guard !isApplying else { return }
        guard AXIsProcessTrusted() else {
            rest("Waiting for Accessibility permission")
            return
        }
        guard !settings.isPaused else {
            rest("Paused")
            return
        }
        guard !IsSecureEventInputEnabled() else {
            rest("Resting while a password is being typed somewhere (secure input is on)")
            return
        }
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let bundleIdentifier = app.bundleIdentifier else {
            rest("Ready: click in a text field in another app")
            return
        }
        let name = app.localizedName ?? "This app"
        guard !excludedBundleIdentifiers.contains(bundleIdentifier) else {
            rest("\(name) is never checked (password managers and terminals are left alone)")
            return
        }
        guard !settings.isBlocked(bundleIdentifier) else {
            rest("Switched off for \(name)")
            return
        }

        let processID = app.processIdentifier
        prepareAccessibility(for: app, bundleIdentifier: bundleIdentifier)
        guard let element = targetElement(for: processID) else {
            rest("\(name): click in a text field to begin")
            return
        }
        if let oversizedElement, CFEqual(oversizedElement, element),
           let count = AX.int(element, kAXNumberOfCharactersAttribute as String), count > longestCheckedText {
            // Still too long: no need to fetch all of it again to find that out.
            rest("\(name): too much text to check at once")
            self.oversizedElement = element
            return
        }
        oversizedElement = nil
        guard let text = readText(from: element) else {
            rest("\(name): this text field cannot be read by assistive apps")
            return
        }
        guard text.utf16.count <= longestCheckedText else {
            rest("\(name): too much text to check at once")
            oversizedElement = element
            return
        }
        currentAppName = name
        currentBundleID = bundleIdentifier

        let elementChanged = currentElement.map({ !CFEqual($0, element) }) ?? true
        if elementChanged {
            currentElement = element
            currentPID = processID
            currentRole = AX.string(element, kAXRoleAttribute as String) ?? ""
            currentIsWeb = usesWebEngine(app, bundleIdentifier: bundleIdentifier)
                || AX.attributeNames(element).contains("AXDOMClassList")
            elementSupportsBounds = AX.parameterizedAttributeNames(element)
                .contains(kAXBoundsForRangeParameterizedAttribute as String)
            currentViewport = viewport(of: element)
            pendingText = nil
            needsReanalysis = true
            lastActivity = Date()
        }

        // Only the part of the field that is in view counts: a long document
        // runs on above and below its window.
        var elementFrame = AX.frame(of: element)
        if let frame = elementFrame, let viewport = currentViewport,
           let window = AX.frame(of: viewport) {
            let inView = frame.intersection(window)
            if !inView.isNull, inView.width > 0, inView.height > 0 {
                elementFrame = inView
            }
        }
        lastElementFrame = elementFrame

        if coachHasNews, !card.isVisible, !reviewPanel.isVisible {
            // A sentence has been proofread: fold its corrections in.
            coachHasNews = false
            needsReanalysis = true
        }
        if let deferredCaret, text == currentText,
           AX.range(element, kAXSelectedTextRangeAttribute as String)?.location != deferredCaret {
            // The cursor has left a word that was still being typed: check it now.
            needsReanalysis = true
        }

        if needsReanalysis || text != currentText {
            if needsReanalysis || pendingText == text {
                analyse(text, in: element, frame: elementFrame)
            } else {
                // Still typing: wait one beat so the check runs once, not on
                // every keystroke. Underlines before the words being typed
                // stay where they are meanwhile, rather than blinking.
                pendingText = text
                lastActivity = Date()
                dismissPopup()
                withdrawSelection()
                keepMarks(before: SystemWritingMonitor.commonPrefix(currentText, text))
                updateWidget(elementFrame: elementFrame)
                return
            }
        } else if !currentSuggestions.isEmpty {
            refreshMarksIfTextMoved(in: element, frame: elementFrame)
            updateCaretCard(in: element)
        }

        updateWidget(elementFrame: elementFrame)
        updateHover(in: element)
        updateSelection(in: element)
    }

    /// A selection of a few words or more that has come to rest gets the
    /// small tab beside it, which opens the rewrite card.
    private func updateSelection(in element: AXUIElement) {
        let source = currentText as NSString
        guard settings.selectionHelp, fieldIsChecked, elementSupportsBounds,
              let selection = AX.range(element, kAXSelectedTextRangeAttribute as String),
              selection.length >= 6, selection.location >= 0,
              NSMaxRange(selection) <= source.length else {
            withdrawSelection()
            return
        }
        // A selection still being dragged out, or a click on the card itself.
        guard NSEvent.pressedMouseButtons & 1 == 0 else { return }

        // Spaces and line breaks at either end are left where they are.
        var range = selection
        func isSpace(_ index: Int) -> Bool {
            let unit = source.character(at: index)
            return unit == 32 || unit == 9 || unit == 10 || unit == 13
        }
        while range.length > 0, isSpace(range.location) {
            range = NSRange(location: range.location + 1, length: range.length - 1)
        }
        while range.length > 0, isSpace(NSMaxRange(range) - 1) {
            range.length -= 1
        }
        let passage = source.substring(with: range)
        guard SelectionAssist.isWorthOffering(passage), !SystemWritingMonitor.looksPrivate(passage) else {
            withdrawSelection()
            return
        }
        if assistedSelection != range, selectionRest != range {
            // New: look once more before showing anything.
            withdrawSelection()
            selectionRest = range
            lastActivity = Date()
            return
        }
        guard let first = AX.bounds(for: NSRange(location: range.location, length: 1), in: element),
              let whole = AX.bounds(for: range, in: element),
              first.height > 4, whole.height > 0,
              lastElementFrame.map({ $0.insetBy(dx: -4, dy: -4).intersects(first) }) ?? true else {
            // Not to be found, or scrolled out of sight.
            selectionAssist.withdraw()
            assistedSelection = nil
            return
        }
        let inView = lastElementFrame.map { whole.intersection($0) } ?? whole
        assistedSelection = range
        selectionAssist.offer(
            passage,
            line: first,
            bounds: inView.isEmpty ? whole : inView,
            tone: settings.tone
        )
    }

    private func withdrawSelection() {
        selectionAssist.withdraw()
        assistedSelection = nil
        selectionRest = nil
    }

    /// While typing, only the underlines that come wholly before the change
    /// are known to be in the right place still.
    private func keepMarks(before position: Int) {
        let steady = Set(currentSuggestions.filter { NSMaxRange($0.range) < position }.map(\.id))
        issueRects.removeAll { !steady.contains($0.0) }
        if issueRects.isEmpty {
            underlines.hide()
        } else {
            showUnderlines()
        }
    }

    /// How many UTF-16 units two texts share from the start.
    private static func commonPrefix(_ before: String, _ after: String) -> Int {
        let left = before.utf16
        let right = after.utf16
        var count = 0
        var i = left.startIndex
        var j = right.startIndex
        while i != left.endIndex, j != right.endIndex, left[i] == right[j] {
            count += 1
            left.formIndex(after: &i)
            right.formIndex(after: &j)
        }
        return count
    }

    /// Clicking into an underlined word opens its card, just as pointing at
    /// it does. The cursor has to have moved since the text was checked and
    /// then rest inside the word, so typing and arrowing through the text do
    /// not set cards off.
    private func updateCaretCard(in element: AXUIElement) {
        guard let selection = AX.range(element, kAXSelectedTextRangeAttribute as String),
              selection.length == 0 else {
            caretRest = nil
            caretPinnedID = nil
            return
        }
        guard let rest = caretRest else {
            caretRest = (selection.location, 0)
            return
        }
        guard rest.location == selection.location else {
            caretRest = (selection.location, 0)
            caretArmed = true
            caretPinnedID = nil
            return
        }
        caretRest = (selection.location, rest.ticks + 1)
        guard caretArmed, rest.ticks == 0, !card.isVisible, !reviewPanel.isVisible,
              !selectionAssist.isCardVisible,
              let suggestion = currentSuggestions.first(where: {
                  selection.location > $0.range.location && selection.location < NSMaxRange($0.range)
              }) else { return }
        caretPinnedID = suggestion.id
        hoveredSuggestionID = suggestion.id
        showCard(for: suggestion)
    }

    private func analyse(_ text: String, in element: AXUIElement, frame: CGRect?) {
        needsReanalysis = false
        pendingText = nil
        currentText = text
        clearFeatured()
        caretRest = nil
        caretArmed = false
        caretPinnedID = nil

        fieldIsChecked = isProse(text) && !SystemWritingMonitor.looksPrivate(text)
        guard fieldIsChecked else {
            statusNote = "\(currentAppName): this field is left alone (too short to be prose, or it looks private)"
            withdrawSelection()
            currentAnalysis = nil
            currentSuggestions = []
            sentenceRewrites = []
            issueRects = []
            lastProbe = nil
            underlines.hide()
            dismissPopup()
            if reviewPanel.isVisible {
                refreshReviewPanel()
            }
            return
        }

        let options = AnalysisOptions(
            includeSentenceRewrites: text.utf16.count <= 4_000,
            disabledCategories: settings.disabledCategories
        )
        let analysis = analyser.analyse(
            text,
            tone: settings.tone,
            ignoredWords: settings.ignoredWords,
            options: options,
            supplementary: coach.suggestions(in: text)
        )
        // Finished sentences are proofread on this Mac once typing pauses.
        coach.review(text)
        currentAnalysis = analysis
        var found = analysis.suggestions.filter {
            $0.kind != .sentence && !dismissedKeys.contains(dismissKey(for: $0))
        }
        // A word that is still being typed is not marked as misspelt until it is finished.
        deferredCaret = nil
        if found.contains(where: { $0.kind == .spelling }),
           let caret = AX.range(element, kAXSelectedTextRangeAttribute as String), caret.length == 0 {
            let before = found.count
            found.removeAll { $0.kind == .spelling && NSMaxRange($0.range) == caret.location }
            if found.count != before {
                deferredCaret = caret.location
            }
        }
        currentSuggestions = Array(found.prefix(mostSuggestions))
        let count = currentSuggestions.count
        statusNote = "Checking \(currentAppName): "
            + (count == 0 ? "all clear" : "\(count) \(count == 1 ? "suggestion" : "suggestions")")
        sentenceRewrites = analysis.suggestions.filter { $0.kind == .sentence }
        refreshMarks(in: element, frame: frame)
        if reviewPanel.isVisible {
            refreshReviewPanel()
        }
    }

    /// Single-line fields are only checked when they hold a phrase, which
    /// leaves address bars, user names and file names alone.
    private func isProse(_ text: String) -> Bool {
        guard currentRole != "AXTextArea" else { return true }
        return text.count >= 8 && text.contains(" ")
    }

    private func hideOverlays() {
        card.hide()
        underlines.hide()
        widget.hide()
        reviewPanel.hide()
        withdrawSelection()
        fieldIsChecked = false
        hoveredSuggestionID = nil
        // Nothing about the field is kept once it loses focus.
        currentText = ""
        pendingText = nil
        currentElement = nil
        lastFocused = nil
        lastFocusedTarget = nil
        lastElementFrame = nil
        currentViewport = nil
        currentAnalysis = nil
        currentSuggestions = []
        sentenceRewrites = []
        issueRects = []
        lastProbe = nil
        clearFeatured()
        coach.forgetText()
        coachHasNews = false
        deferredCaret = nil
        litSuggestionID = nil
        caretRest = nil
        caretArmed = false
        caretPinnedID = nil
    }

    private func clearFeatured() {
        featuredRequest += 1
        featuredOffers = []
        featuredIndex = 0
        featuredNote = ""
        rewriteBusy = false
    }

    private func updateWidget(elementFrame: CGRect?) {
        guard let elementFrame, elementFrame.width > 80, elementFrame.height > 14 else {
            widget.hide()
            return
        }
        let words = currentAnalysis?.metrics.wordCount ?? 0
        guard !currentSuggestions.isEmpty || words >= 3 else {
            widget.hide()
            reviewPanel.hide()
            return
        }
        let count = currentSuggestions.count
        let tone = currentAnalysis?.tone ?? .neutral
        let score = currentAnalysis?.score.overall ?? 100
        let noun = count == 1 ? "suggestion" : "suggestions"
        let summary = count == 0
            ? "All clear · \(tone.label) · Score \(score)"
            : "\(count) \(noun) · \(tone.label) · Score \(score)"
        widget.tone = tone
        widget.appName = currentAppName.isEmpty ? "This App" : currentAppName
        widget.placementKey = currentBundleID
        widget.show(
            in: elementFrame,
            state: count == 0 ? .clear : .issues(count),
            summary: summary
        )
    }

    private func updateHover(in element: AXUIElement) {
        guard !currentSuggestions.isEmpty else {
            card.hide()
            return
        }
        // While the card for selected words is open, it has the floor.
        guard !selectionAssist.isCardVisible else { return }
        let mouse = NSEvent.mouseLocation
        var hovered = issueRects
            .first(where: { $0.1.insetBy(dx: -6, dy: -8).contains(mouse) })
            .flatMap { hit in currentSuggestions.first(where: { $0.id == hit.0 }) }
        if hovered == nil, issueRects.isEmpty, !elementSupportsBounds,
           let frame = lastElementFrame, frame.contains(mouse),
           let range = AX.range(at: mouse, in: element) {
            // Apps that cannot say where their text is: fall back to the word under the pointer.
            hovered = currentSuggestions.first { NSLocationInRange(range.location, $0.range) }
        }

        if hovered != nil {
            caretPinnedID = nil
        } else if let caretPinnedID, card.isVisible,
                  currentSuggestions.contains(where: { $0.id == caretPinnedID }) {
            // A card opened by clicking into a word stays while the cursor is there.
            return
        }

        let pointerIsInCard = card.isVisible
            && NSMouseInRect(mouse, card.frame.insetBy(dx: -18, dy: -18), false)
        let pointerIsInReview = reviewPanel.isVisible
            && NSMouseInRect(mouse, reviewPanel.frame, false)
        if !pointerIsInCard, !pointerIsInReview, hovered?.id != hoveredSuggestionID {
            hoveredSuggestionID = hovered?.id
            if let hovered {
                hidePopupTimer?.invalidate()
                hidePopupTimer = nil
                showCard(for: hovered)
            } else {
                schedulePopupDismiss()
            }
        }
    }

    private func toggleReviewPanel() {
        if reviewPanel.isVisible {
            reviewPanel.hide()
        } else {
            dismissPopup()
            aiAvailable = AppleIntelligence.isAvailable
            refreshReviewPanel()
            reviewPanel.show(anchoredTo: widget.frame, beside: lastElementFrame)
        }
    }

    private func refreshReviewPanel() {
        let rewriteState: ReviewPanelController.RewriteState
        if rewriteBusy {
            rewriteState = .busy
        } else if aiAvailable, currentText.count <= AppleIntelligence.longestPassage {
            rewriteState = .ready
        } else {
            rewriteState = .unavailable
        }
        let featured = featuredOffers.indices.contains(featuredIndex) ? featuredOffers[featuredIndex] : nil
        reviewPanel.update(
            score: currentAnalysis?.score ?? WritingScore(),
            tone: currentAnalysis?.tone ?? .neutral,
            suggestions: currentSuggestions,
            text: currentText,
            wordCount: currentAnalysis?.metrics.wordCount ?? 0,
            featured: featured,
            featuredNote: featuredNote,
            featuredPosition: (featuredIndex + 1, max(1, featuredOffers.count)),
            rewriteState: rewriteState
        )
    }

    // MARK: - Finding the text field

    /// Web-based apps (Slack, Teams, browsers) only describe their text fields
    /// to assistive software once it asks. Done once for each app.
    private func prepareAccessibility(for app: NSRunningApplication, bundleIdentifier: String) {
        let processID = app.processIdentifier
        guard !preparedPIDs.contains(processID) else { return }
        if preparedPIDs.count > 64 {
            preparedPIDs.removeAll()
        }
        preparedPIDs.insert(processID)
        guard !bundleIdentifier.hasPrefix("com.apple.") else { return }
        let application = AXUIElementCreateApplication(processID)
        guard usesWebEngine(app, bundleIdentifier: bundleIdentifier) else { return }
        if isElectron(app) {
            // Electron's own switch: turns on its text tree without other side effects.
            AX.set(application, "AXManualAccessibility", kCFBooleanTrue)
        } else {
            AX.set(application, "AXEnhancedUserInterface", kCFBooleanTrue)
        }
    }

    private func usesWebEngine(_ app: NSRunningApplication, bundleIdentifier: String) -> Bool {
        let processID = app.processIdentifier
        if let known = webEnginePIDs[processID] {
            return known
        }
        var result = chromiumBrowsers.contains(bundleIdentifier)
        if !result, let frameworks = app.bundleURL?.appendingPathComponent("Contents/Frameworks") {
            result = webFrameworks.contains {
                FileManager.default.fileExists(atPath: frameworks.appendingPathComponent($0).path)
            }
        }
        if webEnginePIDs.count > 64 {
            webEnginePIDs.removeAll()
        }
        webEnginePIDs[processID] = result
        return result
    }

    private func isElectron(_ app: NSRunningApplication) -> Bool {
        guard let frameworks = app.bundleURL?.appendingPathComponent("Contents/Frameworks") else {
            return false
        }
        return FileManager.default.fileExists(
            atPath: frameworks.appendingPathComponent("Electron Framework.framework").path
        )
    }

    /// The scroll area a text view sits in, or else its window.
    private func viewport(of element: AXUIElement) -> AXUIElement? {
        var current = element
        for _ in 0..<4 {
            guard let parent = AX.element(current, kAXParentAttribute as String) else { break }
            if AX.string(parent, kAXRoleAttribute as String) == (kAXScrollAreaRole as String) {
                return parent
            }
            current = parent
        }
        return AX.element(element, kAXWindowAttribute as String)
    }

    private func targetElement(for processID: pid_t) -> AXUIElement? {
        let application = AXUIElementCreateApplication(processID)
        guard let focused = AX.element(application, kAXFocusedUIElementAttribute as String) else {
            lastFocused = nil
            lastFocusedTarget = nil
            return nil
        }
        if let lastFocused, CFEqual(lastFocused, focused) {
            return lastFocusedTarget
        }
        lastFocused = focused
        lastFocusedTarget = resolveTarget(from: focused)
        return lastFocusedTarget
    }

    private func resolveTarget(from focused: AXUIElement) -> AXUIElement? {
        if isEligible(focused) {
            return focused
        }
        // In web content the focus can sit on a paragraph inside the editable area.
        for attribute in ["AXHighestEditableAncestor", "AXEditableAncestor"] {
            if let ancestor = AX.element(focused, attribute), isEligible(ancestor) {
                return ancestor
            }
        }
        return nil
    }

    private func isEligible(_ element: AXUIElement) -> Bool {
        guard let role = AX.string(element, kAXRoleAttribute as String),
              permittedRoles.contains(role) else {
            return false
        }
        if let subrole = AX.string(element, kAXSubroleAttribute as String),
           subrole == (kAXSecureTextFieldSubrole as String) || subrole == (kAXSearchFieldSubrole as String) {
            return false
        }
        return !hasSensitiveLabel(element)
    }

    /// Fields whose label, placeholder or description mentions a password,
    /// code or card detail are left alone even when the app does not mark
    /// them as secure.
    private func hasSensitiveLabel(_ element: AXUIElement) -> Bool {
        let labels = [
            AX.string(element, kAXDescriptionAttribute as String),
            AX.string(element, kAXTitleAttribute as String),
            AX.string(element, kAXPlaceholderValueAttribute as String),
            AX.string(element, kAXHelpAttribute as String)
        ]
        let label = labels.compactMap { $0 }.joined(separator: " ").lowercased()
        guard !label.isEmpty else { return false }
        if sensitivePhrases.contains(where: label.contains) {
            return true
        }
        let words = label.split(whereSeparator: { !$0.isLetter }).map(String.init)
        return words.contains(where: sensitiveWords.contains)
    }

    private func readText(from element: AXUIElement) -> String? {
        if let value = AX.string(element, kAXValueAttribute as String) {
            return value
        }
        // Some editors only hand out their text by range.
        guard let count = AX.int(element, kAXNumberOfCharactersAttribute as String),
              count > 0, count <= longestCheckedText else {
            return nil
        }
        return AX.string(for: NSRange(location: 0, length: count), in: element)
    }

    /// Text that looks like a card number, a one-time code or a credential.
    /// A field holding such text is left alone entirely.
    static func looksPrivate(_ text: String) -> Bool {
        let compact = text.replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")
        // Nothing but digits: a one-time code, or a card or account number.
        if compact.count >= 4 && compact.count <= 8,
           compact.allSatisfy(\.isNumber) {
            return true
        }
        if compact.count >= 12 && compact.count <= 19,
           compact.allSatisfy(\.isNumber) {
            return true
        }
        let lower = text.lowercased()
        let credentialMarkers = [
            "password:", "password is", "passcode:", "passphrase:", "pwd:", "otp:",
            "one-time code:", "recovery code:", "security code:", "secret:", "api key:",
            "token:", "bearer ", "private key", "-----begin", "cvv", "cvc"
        ]
        if credentialMarkers.contains(where: lower.contains) {
            return true
        }
        // Access keys and tokens anywhere in the text, by their well-known shapes.
        let whole = NSRange(location: 0, length: (text as NSString).length)
        if secretShapes.contains(where: { $0.firstMatch(in: text, range: whole) != nil }) {
            return true
        }
        // A card number in the middle of a sentence: 13 to 19 digits that pass
        // the check every card number passes, which a telephone number rarely does.
        for match in digitRuns?.matches(in: text, range: whole) ?? [] {
            let digits = (text as NSString).substring(with: match.range).compactMap(\.wholeNumberValue)
            if digits.count >= 13, digits.count <= 19, passesCardCheck(digits) {
                return true
            }
        }
        return false
    }

    private static let secretShapes: [NSRegularExpression] = [
        #"\bsk-[A-Za-z0-9_\-]{16,}"#,
        #"\bgh[pousr]_[A-Za-z0-9]{20,}"#,
        #"\bgithub_pat_[A-Za-z0-9_]{20,}"#,
        #"\bAKIA[0-9A-Z]{16}\b"#,
        #"\bxox[abprs]-[A-Za-z0-9\-]{10,}"#,
        #"\bAIza[0-9A-Za-z_\-]{30,}"#,
        #"\beyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{6,}"#
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    private static let digitRuns = try? NSRegularExpression(pattern: #"(?<![\d.])(?:\d[ \-]?){12,18}\d(?![\d.])"#)

    /// The Luhn check.
    private static func passesCardCheck(_ digits: [Int]) -> Bool {
        var sum = 0
        for (index, digit) in digits.reversed().enumerated() {
            if index % 2 == 1 {
                let doubled = digit * 2
                sum += doubled > 9 ? doubled - 9 : doubled
            } else {
                sum += digit
            }
        }
        return sum % 10 == 0
    }

    // MARK: - Underlines

    private func refreshMarks(in element: AXUIElement, frame: CGRect?) {
        lastProbe = nil
        guard elementSupportsBounds else {
            issueRects = []
            underlines.hide()
            return
        }
        var rects: [(UUID, CGRect)] = []
        var budget = 48
        for (index, suggestion) in currentSuggestions.enumerated() {
            let rect = AX.bounds(for: suggestion.range, in: element)
            if index == 0 {
                lastProbe = rect
            }
            guard let rect, rect.width > 0, rect.height > 0, rect.height < 400 else { continue }
            if let frame, !frame.insetBy(dx: -6, dy: -6).intersects(rect) {
                continue
            }
            if rect.height >= 30, suggestion.range.length >= 8, budget > 0 {
                // Possibly wrapped over several lines: underline each line.
                for line in lineRects(for: suggestion.range, whole: rect, in: element, budget: &budget) {
                    rects.append((suggestion.id, line))
                }
            } else {
                rects.append((suggestion.id, rect))
            }
        }
        issueRects = rects
        showUnderlines()
    }

    /// Words that wrap over several lines come back from the app as one tall
    /// box. Halving the range until each piece sits on one line gives a
    /// rectangle for every line. `budget` caps the questions asked of the app.
    private func lineRects(
        for range: NSRange,
        whole: CGRect,
        in element: AXUIElement,
        budget: inout Int
    ) -> [CGRect] {
        budget -= 1
        guard let first = AX.bounds(for: NSRange(location: range.location, length: 1), in: element),
              first.height > 4, whole.height > first.height * 1.6 else {
            return [whole]
        }
        var pieces: [CGRect] = []
        split(range, whole: whole, lineHeight: first.height, in: element, budget: &budget, into: &pieces)
        var lines: [CGRect] = []
        for piece in pieces.sorted(by: { $0.midY > $1.midY }) {
            if let last = lines.last, abs(last.midY - piece.midY) < first.height * 0.5 {
                lines[lines.count - 1] = last.union(piece)
            } else {
                lines.append(piece)
            }
        }
        return lines
    }

    private func split(
        _ range: NSRange,
        whole: CGRect,
        lineHeight: CGFloat,
        in element: AXUIElement,
        budget: inout Int,
        into pieces: inout [CGRect]
    ) {
        guard whole.height > lineHeight * 1.6, range.length >= 2, budget > 0 else {
            pieces.append(whole)
            return
        }
        let half = range.length / 2
        let halves = [
            NSRange(location: range.location, length: half),
            NSRange(location: range.location + half, length: range.length - half)
        ]
        for part in halves {
            budget -= 1
            guard let rect = AX.bounds(for: part, in: element), rect.width > 0, rect.height > 0 else { continue }
            split(part, whole: rect, lineHeight: lineHeight, in: element, budget: &budget, into: &pieces)
        }
    }

    /// One cheap question (where is the first mark now?) tells us whether the
    /// field has scrolled or its window has moved.
    private func refreshMarksIfTextMoved(in element: AXUIElement, frame: CGRect?) {
        guard elementSupportsBounds, let first = currentSuggestions.first else { return }
        let probe = AX.bounds(for: first.range, in: element)
        let moved: Bool
        switch (probe, lastProbe) {
        case (nil, nil):
            moved = false
        case let (now?, before?):
            moved = abs(now.minX - before.minX) > 0.5 || abs(now.minY - before.minY) > 0.5
                || abs(now.width - before.width) > 0.5
        default:
            moved = true
        }
        if moved {
            dismissPopup()
            refreshMarks(in: element, frame: frame)
        }
    }

    private func showUnderlines() {
        var marks: [UnderlineOverlay.Mark] = []
        var lit: [UnderlineOverlay.Mark] = []
        for entry in issueRects {
            guard let suggestion = currentSuggestions.first(where: { $0.id == entry.0 }) else { continue }
            let mark = UnderlineOverlay.Mark(rect: entry.1, color: PoshTheme.color(for: suggestion.category))
            marks.append(mark)
            if suggestion.id == litSuggestionID {
                lit.append(mark)
            }
        }
        underlines.show(marks, highlighted: lit)
    }

    // MARK: - Suggestion card

    private func showCard(for suggestion: WritingSuggestion) {
        let anchor: CGRect
        if let rect = issueRects.first(where: { $0.0 == suggestion.id })?.1 {
            anchor = rect
        } else {
            let mouse = NSEvent.mouseLocation
            anchor = CGRect(x: mouse.x, y: mouse.y - 8, width: 1, height: 16)
        }
        // Offer the whole sentence too, when polishing it would change more than this phrase.
        let sentence = sentenceRewrites.first { rewrite in
            suggestion.range.location >= rewrite.range.location
                && NSMaxRange(suggestion.range) <= NSMaxRange(rewrite.range)
                && rewrite.range != suggestion.range
        }
        card.show(
            suggestion,
            original: originalSnippet(for: suggestion, shorten: false),
            alternatives: SuggestionCardPanel.spellingAlternatives(for: suggestion, in: currentText),
            sentence: sentence,
            anchor: anchor,
            aiAvailable: aiAvailable
        )
        // The words the card is about are washed with their colour.
        litSuggestionID = suggestion.id
        if underlines.isVisible {
            showUnderlines()
        }
    }

    // MARK: - Whole-message rewrites and translation

    /// What a rewrite from the review panel applies to: the selected words
    /// when a phrase or more is selected, otherwise everything in the field.
    private func rewriteTarget() -> (text: String, range: NSRange, name: String) {
        let source = currentText as NSString
        if let element = currentElement,
           let selection = AX.range(element, kAXSelectedTextRangeAttribute as String),
           selection.length >= 8, selection.location >= 0,
           NSMaxRange(selection) <= source.length {
            return (source.substring(with: selection), selection, "selection")
        }
        return (currentText, NSRange(location: 0, length: source.length), "whole message")
    }

    private func featured(_ replacement: String, range: NSRange) -> WritingSuggestion {
        WritingSuggestion(
            range: range,
            title: "Rewrite",
            explanation: featuredNote,
            replacement: replacement,
            kind: .sentence
        )
    }

    /// Offers a rewrite of the selection, or of everything in the field: the
    /// instant rule-based version first, then alternatives from Apple
    /// Intelligence when available.
    private func rewriteWholeMessage(_ style: RewriteStyle) {
        guard !rewriteBusy, !currentText.isEmpty else { return }
        clearFeatured()
        let ticket = featuredRequest
        let checkedText = currentText
        let target = rewriteTarget()
        let passage = target.text
        featuredNote = "\(style.label) · \(target.name)"

        let instant = style == .polish
            ? analyser.polish(passage, tone: settings.tone, ignoredWords: settings.ignoredWords)
            : analyser.transform(passage, mode: style.mode)
        if instant != passage {
            featuredOffers.append(featured(instant, range: target.range))
        }

        let useModel = aiAvailable && passage.count <= AppleIntelligence.longestPassage
        guard useModel else {
            if featuredOffers.isEmpty {
                featuredNote = "Nothing different to suggest"
                featuredOffers = [advisory("No rewrite this time")]
            }
            refreshReviewPanel()
            return
        }
        rewriteBusy = true
        refreshReviewPanel()
        Task { @MainActor in
            let rewrites = await AppleIntelligence.alternatives(for: passage, style: style, tone: settings.tone)
            guard ticket == featuredRequest, checkedText == currentText else { return }
            rewriteBusy = false
            for rewrite in rewrites where !featuredOffers.contains(where: { $0.replacement == rewrite }) {
                featuredOffers.append(featured(rewrite, range: target.range))
            }
            if featuredOffers.isEmpty {
                featuredNote = "Nothing different to suggest"
                featuredOffers = [advisory("No rewrite this time")]
            } else if !rewrites.isEmpty {
                featuredNote = "\(style.label) · written on this Mac, do read it through"
            }
            refreshReviewPanel()
        }
    }

    private func translateWholeMessage(to name: String, identifier: String) {
        guard !rewriteBusy, !currentText.isEmpty else { return }
        clearFeatured()
        let ticket = featuredRequest
        let checkedText = currentText
        let target = rewriteTarget()
        rewriteBusy = true
        refreshReviewPanel()
        Task { @MainActor in
            let translated = await PoshTranslator.translate(target.text, to: identifier)
            guard ticket == featuredRequest, checkedText == currentText else { return }
            rewriteBusy = false
            if let translated {
                featuredNote = "Translated to \(name) on this Mac · \(target.name)"
                featuredOffers = [featured(translated, range: target.range)]
            } else {
                featuredNote = "Download \(name) in System Settings → Language & Region → Translation Languages"
                featuredOffers = [advisory("\(name) is not installed")]
            }
            refreshReviewPanel()
        }
    }

    private func advisory(_ message: String) -> WritingSuggestion {
        WritingSuggestion(
            range: NSRange(location: 0, length: 0),
            title: message,
            explanation: featuredNote,
            replacement: message,
            kind: .sentence,
            isAdvisory: true
        )
    }

    // MARK: - Card housekeeping

    private func schedulePopupDismiss() {
        guard hidePopupTimer == nil else { return }
        hidePopupTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.hidePopupTimer = nil
                let mouse = NSEvent.mouseLocation
                let overCard = self.card.isVisible
                    && NSMouseInRect(mouse, self.card.frame.insetBy(dx: -18, dy: -18), false)
                let overIssue = self.issueRects.contains {
                    $0.1.insetBy(dx: -10, dy: -12).contains(mouse)
                }
                if !overCard && !overIssue {
                    self.dismissPopup()
                }
            }
        }
    }

    private func dismissPopup() {
        hidePopupTimer?.invalidate()
        hidePopupTimer = nil
        card.hide()
        hoveredSuggestionID = nil
        caretPinnedID = nil
        if litSuggestionID != nil {
            litSuggestionID = nil
            if underlines.isVisible {
                showUnderlines()
            }
        }
    }

    /// Hides a suggestion until PoshEnglish is restarted.
    private func dismiss(_ suggestion: WritingSuggestion) {
        if featuredOffers.contains(where: { $0.id == suggestion.id }) {
            clearFeatured()
        } else {
            dismissedKeys.insert(dismissKey(for: suggestion))
            currentSuggestions.removeAll { $0.id == suggestion.id }
            issueRects.removeAll { $0.0 == suggestion.id }
            lastProbe = nil
            showUnderlines()
        }
        dismissPopup()
        if reviewPanel.isVisible {
            refreshReviewPanel()
        }
    }

    /// Dismissed suggestions are remembered as a hash, never as text.
    private func dismissKey(for suggestion: WritingSuggestion) -> Int {
        var hasher = Hasher()
        hasher.combine(suggestion.kind.rawValue)
        hasher.combine(originalSnippet(for: suggestion, shorten: false).lowercased())
        hasher.combine(suggestion.replacement.lowercased())
        return hasher.finalize()
    }

    private func originalSnippet(for suggestion: WritingSuggestion, shorten: Bool = true) -> String {
        guard let range = Range(suggestion.range, in: currentText) else { return "" }
        let text = String(currentText[range])
            .replacingOccurrences(of: "\n", with: " ")
        guard shorten else { return text }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count > 110 ? String(trimmed.prefix(107)) + "…" : trimmed
    }

    // MARK: - Applying suggestions

    /// Applies suggestions from the end of the text backwards, so the ranges
    /// of the ones still to come stay valid. Stops at the first surprise.
    @discardableResult
    private func accept(_ suggestions: [WritingSuggestion]) -> Task<Int, Never>? {
        guard !isApplying, currentElement != nil else { return nil }
        let ordered = suggestions
            .filter { !$0.isAdvisory }
            .sorted { $0.range.location > $1.range.location }
        guard !ordered.isEmpty else { return nil }

        isApplying = true
        underlines.hide()
        dismissPopup()
        return Task { @MainActor in
            var applied = 0
            for suggestion in ordered {
                let outcome = await replace(suggestion)
                if outcome == .failed { break }
                applied += 1
                if outcome == .appliedButChanged { break }
            }
            await finishApplying(applied)
            return applied
        }
    }

    private func finishApplying(_ applied: Int) async {
        if clipboardBorrowed, let snapshot = clipboardSnapshot {
            // Give the app a moment to finish pasting before the clipboard is put back.
            try? await Task.sleep(nanoseconds: 300_000_000)
            PasteReplacer.restore(snapshot, ifStillAt: clipboardChangeCount)
        }
        clipboardSnapshot = nil
        clipboardBorrowed = false
        clipboardChangeCount = nil
        if applied > 0 {
            settings.recordAccepted(applied)
        }
        isApplying = false
        needsReanalysis = true
        pendingText = nil
        noteActivity()
    }

    private func replace(_ suggestion: WritingSuggestion) async -> ReplaceOutcome {
        guard let element = currentElement,
              let range = Range(suggestion.range, in: currentText),
              readText(from: element) == currentText else {
            return .failed
        }
        var updated = currentText
        updated.replaceSubrange(range, with: suggestion.replacement)

        if !currentIsWeb {
            // Native text views: edit through Accessibility and confirm it took.
            if AX.setRange(element, kAXSelectedTextRangeAttribute as String, suggestion.range),
               AX.set(element, kAXSelectedTextAttribute as String, suggestion.replacement as CFString) {
                let now = readText(from: element)
                if now == updated {
                    currentText = updated
                    return .applied
                }
                if now != currentText {
                    return .appliedButChanged
                }
            }
            if AX.isSettable(element, kAXValueAttribute as String),
               AX.set(element, kAXValueAttribute as String, updated as CFString) {
                let now = readText(from: element)
                if now == updated {
                    currentText = updated
                    return .applied
                }
                if now != currentText {
                    return .appliedButChanged
                }
            }
        }
        return await pasteReplacement(suggestion, expecting: updated, in: element)
    }

    /// For web-based apps: select the words through Accessibility, confirm the
    /// selection is exactly right, then paste over it.
    private func pasteReplacement(
        _ suggestion: WritingSuggestion,
        expecting updated: String,
        in element: AXUIElement
    ) async -> ReplaceOutcome {
        guard !IsSecureEventInputEnabled(),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == currentPID,
              AX.isSettable(element, kAXSelectedTextRangeAttribute as String) else {
            return .failed
        }
        if clipboardSnapshot == nil {
            guard let snapshot = PasteReplacer.snapshot() else { return .failed }
            clipboardSnapshot = snapshot
        }
        guard AX.setRange(element, kAXSelectedTextRangeAttribute as String, suggestion.range) else {
            return .failed
        }
        try? await Task.sleep(nanoseconds: 90_000_000)
        // Paste goes to whichever field has the keyboard, so that must still
        // be this field, with exactly these words selected, in the same app.
        guard AX.range(element, kAXSelectedTextRangeAttribute as String) == suggestion.range,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == currentPID,
              let focused = targetElement(for: currentPID), CFEqual(focused, element),
              !IsSecureEventInputEnabled() else {
            return .failed
        }

        clipboardChangeCount = PasteReplacer.place(suggestion.replacement)
        clipboardBorrowed = true
        guard PasteReplacer.sendPaste(to: currentPID) else { return .failed }

        for _ in 0..<12 {
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard let now = readText(from: element) else { continue }
            if now == updated {
                currentText = updated
                return .applied
            }
            if now != currentText {
                return .appliedButChanged
            }
        }
        return .failed
    }

    // MARK: - Preview

    /// Shows the bar, underlines, card and review panel with sample text, so
    /// the look can be checked without Accessibility access.
    /// - Parameter selection: Shows the tab and card for selected words
    ///   instead of the card for one suggestion.
    func showPreview(selection: Bool = false) {
        let sample = "Send me the favorite report in order to finish it today. i want it asap, thanks."
        let analysis = analyser.analyse(sample, tone: .poshPolite)
        currentText = sample
        currentAnalysis = analysis
        currentSuggestions = analysis.suggestions.filter { $0.kind != .sentence }
        sentenceRewrites = analysis.suggestions.filter { $0.kind == .sentence }
        aiAvailable = AppleIntelligence.isAvailable

        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let field = CGRect(x: visible.midX - 520, y: visible.midY - 40, width: 900, height: 110)
        lastElementFrame = field
        issueRects = currentSuggestions.prefix(4).enumerated().map { index, suggestion in
            (suggestion.id, CGRect(x: field.minX + 24 + CGFloat(index) * 128, y: field.maxY - 44, width: 92, height: 18))
        }
        showUnderlines()
        widget.show(in: field, state: .issues(currentSuggestions.count), summary: "Preview")
        if selection {
            let words = CGRect(x: field.minX + 24, y: field.maxY - 44, width: 430, height: 18)
            selectionAssist.offer(
                "Send me the favorite report in order to finish it today.",
                line: CGRect(x: words.minX, y: words.minY, width: 8, height: words.height),
                bounds: words,
                tone: .poshPolite
            )
            selectionAssist.open()
            return
        }
        refreshReviewPanel()
        reviewPanel.show(anchoredTo: widget.frame)
        if let first = currentSuggestions.first {
            hoveredSuggestionID = first.id
            showCard(for: first)
            // Then show how Rephrase offers several wordings with a Next button.
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
                self?.card.demonstrate(.rephrase)
            }
        }
        // In the development tree, save pictures of the bar for checking.
        if let folder = PoshRuntime.developmentFolder {
            widget.savePreviewImages(to: folder)
        }
    }
}
