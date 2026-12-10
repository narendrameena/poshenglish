import AppKit
import PoshEnglishCore

/// Help for selected words. Select a few words and a small tab appears beside
/// them; click the tab and a card opens under the selection with four tabs of
/// its own: Improve, Rephrase, Translate and More. The card shows the new
/// wording and little else: click the wording and it goes in place of the
/// selected words.
///
/// The owner says what is selected and where it is on screen, and does the
/// replacing. Everything here is the tab, the card and the writing.
@MainActor
final class SelectionAssist: NSObject {
    enum Tab: Int, CaseIterable {
        case improve
        case rephrase
        case translate
        case more

        var title: String {
            switch self {
            case .improve: "Improve"
            case .rephrase: "Rephrase"
            case .translate: "Translate"
            case .more: "More"
            }
        }
    }

    /// Puts the wording in place of the selected words.
    var onAccept: ((String) -> Void)?
    /// Opens the Rewrite tab with the selected words.
    var onRevise: ((String) -> Void)?
    /// Called as the card opens, so that any other card can make way for it.
    var onOpen: (() -> Void)?
    /// For the self-test: everything works, but nothing is seen.
    private let isQuiet: Bool

    private struct Offer {
        let text: String
        let note: String
    }

    // What is selected, and where it is on screen.
    private(set) var text = ""
    private var line = NSRect.zero
    private var bounds = NSRect.zero
    private var tone = WritingTone.poshPolite

    // What the card is showing.
    private var tab = Tab.improve
    private var moreStyle = RewriteStyle.shorten
    private var offers: [Offer] = []
    private var offerIndex = 0
    private var message = ""
    private(set) var isWorking = false
    private var request = 0
    private var cache: [String: [Offer]] = [:]
    private let analyser = LocalWritingAnalyser()

    private var handlePanel: NSPanel?
    private let handle = SelectionHandleView()
    private var cardPanel: NSPanel?
    private var root: NSStackView?
    private let tabButtons: [SelectionOptionButton]
    private let styleButtons: [SelectionOptionButton]
    private let languagePopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private let optionsRow = NSStackView()
    /// The suggested wording. It is the thing to click.
    private let wordingView: WordingView
    /// Where the wording came from. Only when "Show Reasons in Pop-Ups" is on.
    private let noteLabel = NSTextField(wrappingLabelWithString: "")
    private let pagerLabel = NSTextField(labelWithString: "")
    /// Turns while Apple Intelligence is still writing.
    private let spinner = WidgetSpinnerView()
    private let footer = NSStackView()
    private var previousButton = NSButton()
    private var nextButton = NSButton()
    private var copyButton = NSButton()
    private var reviseButton = NSButton()
    private var copyTicket = 0

    private static let cardWidth: CGFloat = 420
    private static let cardInset: CGFloat = 14
    private let width = SelectionAssist.cardWidth
    private let inset = SelectionAssist.cardInset
    private static let styles: [(title: String, style: RewriteStyle)] = [
        ("Shorter", .shorten), ("Friendlier", .friendlier), ("More formal", .moreFormal)
    ]

    var isHandleVisible: Bool { handlePanel?.isVisible ?? false }
    var isCardVisible: Bool { cardPanel?.isVisible ?? false }
    var isVisible: Bool { isHandleVisible || isCardVisible }
    var cardFrame: NSRect { cardPanel?.frame ?? .zero }
    /// The wording on show, if there is one.
    var wording: String? {
        offers.indices.contains(offerIndex) ? offers[offerIndex].text : nil
    }

    /// A few words at least, and not more than the card can show.
    static func isWorthOffering(_ passage: String) -> Bool {
        let trimmed = passage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 6, trimmed.utf16.count <= 1_500 else { return false }
        let words = trimmed.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" })
        return words.count >= 2 && trimmed.contains(where: \.isLetter)
    }

    init(quiet: Bool = false) {
        isQuiet = quiet
        tabButtons = Tab.allCases.map { SelectionOptionButton(title: $0.title, kind: .tab) }
        styleButtons = SelectionAssist.styles.map { SelectionOptionButton(title: $0.title, kind: .chip) }
        wordingView = WordingView(width: SelectionAssist.cardWidth - SelectionAssist.cardInset * 2)
        super.init()
        for (index, button) in tabButtons.enumerated() {
            button.tag = index
            button.target = self
            button.action = #selector(tabPressed(_:))
        }
        for (index, button) in styleButtons.enumerated() {
            button.tag = index
            button.target = self
            button.action = #selector(stylePressed(_:))
        }
        handle.onClick = { [weak self] in
            self?.toggle()
        }
        wordingView.onClick = { [weak self] in
            self?.performAccept()
        }
    }

    // MARK: - For the owner

    /// Shows the tab beside the selected words, or moves it if they have moved.
    /// - Parameters:
    ///   - line: The first line of the selection, on screen.
    ///   - bounds: All of the selection, on screen.
    func offer(_ passage: String, line: NSRect, bounds: NSRect, tone: WritingTone) {
        if passage != text {
            closeCard()
            text = passage
            cache = [:]
            tab = .improve
        }
        self.line = line
        self.bounds = bounds
        self.tone = tone
        let panel = handlePanel ?? makeHandlePanel()
        handlePanel = panel
        placeHandle()
        if !panel.isVisible {
            panel.alphaValue = isQuiet ? 0 : 1
            panel.orderFrontRegardless()
        }
        if isCardVisible {
            placeCard()
        }
    }

    /// The selection has gone: the tab and the card go too, and nothing of
    /// the words is kept.
    func withdraw() {
        closeCard()
        handlePanel?.orderOut(nil)
        text = ""
        cache = [:]
        offers = []
        offerIndex = 0
        message = ""
        wordingView.clear()
        noteLabel.stringValue = ""
        spinner.isSpinning = false
    }

    /// Opens the card, as a click on the tab would.
    func open() {
        guard !text.isEmpty else { return }
        onOpen?()
        let panel = cardPanel ?? makeCardPanel()
        cardPanel = panel
        handle.isOpen = true
        load()
        panel.alphaValue = isQuiet ? 0 : 1
        panel.orderFrontRegardless()
        placeCard()
        turnSpinner()
    }

    /// Accepts the wording on show, as a click on it would.
    func performAccept() {
        guard let wording else { return }
        let handler = onAccept
        withdraw()
        handler?(wording)
    }

    /// True when the wording on show can be clicked to use it.
    var isWordingClickable: Bool {
        wordingView.isClickable
    }

    /// Presses the wording on show, as VoiceOver and the like would. False
    /// when there is only a message there, which is not for clicking.
    @discardableResult
    func clickWording() -> Bool {
        wordingView.accessibilityPerformPress()
    }

    /// For the self-test: presses the pointer on the wording and lets go,
    /// either still on it or after sliding off it. The press goes through
    /// the card's window, as a real click does.
    func pressWording(releasingInside: Bool) {
        guard let cardPanel else { return }
        cardPanel.contentView?.layoutSubtreeIfNeeded()
        let inside = wordingView.convert(
            NSPoint(x: wordingView.bounds.midX, y: wordingView.bounds.midY),
            to: nil
        )
        let outside = NSPoint(x: inside.x, y: -40)
        func event(_ type: NSEvent.EventType, at point: NSPoint) -> NSEvent? {
            NSEvent.mouseEvent(
                with: type,
                location: point,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: cardPanel.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 1
            )
        }
        guard let down = event(.leftMouseDown, at: inside),
              let up = event(.leftMouseUp, at: releasingInside ? inside : outside) else { return }
        cardPanel.sendEvent(down)
        cardPanel.sendEvent(up)
    }

    /// Chooses a tab, as a click on it would.
    func choose(_ tab: Tab) {
        self.tab = tab
        load()
    }

    // MARK: - Tab and card

    private func toggle() {
        if isCardVisible {
            closeCard()
        } else {
            open()
        }
    }

    private func closeCard() {
        request += 1
        isWorking = false
        spinner.isSpinning = false
        cardPanel?.orderOut(nil)
        handle.isOpen = false
    }

    private func screenFrame(for rect: NSRect) -> NSRect {
        NSScreen.screens.first(where: { $0.frame.intersects(rect) })?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }

    /// In the margin beside the first selected line, or just above where the
    /// selection starts when there is no margin.
    private func placeHandle() {
        guard let handlePanel else { return }
        let size = handlePanel.frame.size
        let visible = screenFrame(for: line)
        var origin = NSPoint(x: line.minX - size.width - 6, y: line.midY - size.height / 2)
        if origin.x < visible.minX + 2 {
            origin = NSPoint(x: line.minX, y: line.maxY + 2)
        }
        origin.y = min(max(origin.y, visible.minY + 2), visible.maxY - size.height - 2)
        handlePanel.setFrameOrigin(origin)
    }

    /// Under the selected words, or above them when there is no room below.
    private func placeCard() {
        guard let cardPanel else { return }
        let size = cardPanel.frame.size
        let visible = screenFrame(for: bounds)
        var x = bounds.minX - 6
        var y = bounds.minY - size.height - 8
        if y < visible.minY + 8 {
            y = bounds.maxY + 8
        }
        x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
        y = min(max(y, visible.minY + 8), visible.maxY - size.height - 8)
        cardPanel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func makeHandlePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 26, height: 28),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        configure(panel)
        panel.contentView = handle
        return panel
    }

    private func configure(_ panel: NSPanel) {
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    }

    private func icon(_ symbol: String, label: String, action: Selector) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11.5, weight: .medium))
        let button = NSButton(image: image ?? NSImage(), target: self, action: action)
        button.isBordered = false
        button.contentTintColor = .secondaryLabelColor
        button.toolTip = label
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: 20).isActive = true
        button.heightAnchor.constraint(equalToConstant: 22).isActive = true
        return button
    }

    private func makeCardPanel() -> NSPanel {
        let content = width - inset * 2
        let glass = GlassView(material: .popover, scrim: true)
        glass.cornerRadius = 14
        glass.outline()

        var tabViews: [NSView] = tabButtons
        tabViews.append(SpacerView())
        let tabs = NSStackView(views: tabViews)
        tabs.orientation = .horizontal
        tabs.alignment = .centerY
        tabs.spacing = 18

        let rule = NSBox()
        rule.boxType = .separator

        languagePopUp.controlSize = .small
        languagePopUp.font = .systemFont(ofSize: 11.5)
        languagePopUp.removeAllItems()
        languagePopUp.addItems(withTitles: PoshTranslator.languages.map(\.name))
        languagePopUp.selectItem(withTitle: language.name)
        languagePopUp.target = self
        languagePopUp.action = #selector(languageChosen)
        languagePopUp.setAccessibilityLabel("Language")
        var options: [NSView] = [languagePopUp]
        options.append(contentsOf: styleButtons)
        options.append(SpacerView())
        optionsRow.setViews(options, in: .leading)
        optionsRow.orientation = .horizontal
        optionsRow.alignment = .centerY
        optionsRow.spacing = 6

        // The wording is the thing to click, so it is all the card shows
        // under its tabs. Beneath it: other wordings to step through, a
        // copy, and the way to the Rewrite tab.
        pagerLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        pagerLabel.textColor = .secondaryLabelColor
        noteLabel.font = .systemFont(ofSize: 11)
        noteLabel.textColor = .secondaryLabelColor
        noteLabel.maximumNumberOfLines = 2
        noteLabel.preferredMaxLayoutWidth = content
        noteLabel.isHidden = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.widthAnchor.constraint(equalToConstant: 14).isActive = true
        spinner.heightAnchor.constraint(equalToConstant: 14).isActive = true
        spinner.isHidden = true
        spinner.setAccessibilityLabel("Apple Intelligence is writing")

        previousButton = icon("chevron.left", label: "Previous wording", action: #selector(previousPressed))
        nextButton = icon("chevron.right", label: "Next wording", action: #selector(nextPressed))
        copyButton = icon("doc.on.doc", label: "Copy", action: #selector(copyPressed))
        let arrow = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9.5, weight: .regular))
        reviseButton = NSButton(
            title: "Revise in Rewrite",
            image: arrow ?? NSImage(),
            target: self,
            action: #selector(revisePressed)
        )
        reviseButton.isBordered = false
        reviseButton.imagePosition = .imageTrailing
        reviseButton.imageHugsTitle = true
        reviseButton.font = .systemFont(ofSize: 11.5)
        reviseButton.contentTintColor = .secondaryLabelColor
        reviseButton.toolTip = "Open these words in the Rewrite tab"
        for view in [previousButton, pagerLabel, nextButton, SpacerView(), spinner, copyButton, reviseButton] as [NSView] {
            footer.addArrangedSubview(view)
        }
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 10
        footer.setCustomSpacing(2, after: previousButton)
        footer.setCustomSpacing(2, after: pagerLabel)

        let root = NSStackView(views: [tabs, rule, optionsRow, wordingView, noteLabel, footer])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 10
        root.setCustomSpacing(6, after: tabs)
        root.setCustomSpacing(12, after: rule)
        root.setCustomSpacing(8, after: wordingView)
        root.setCustomSpacing(8, after: noteLabel)
        root.edgeInsets = NSEdgeInsets(top: 8, left: inset, bottom: 10, right: inset)
        root.translatesAutoresizingMaskIntoConstraints = false
        glass.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
            root.topAnchor.constraint(equalTo: glass.topAnchor),
            root.bottomAnchor.constraint(equalTo: glass.bottomAnchor)
        ])
        for view in [tabs, rule, optionsRow, footer] as [NSView] {
            view.widthAnchor.constraint(equalToConstant: content).isActive = true
        }
        self.root = root

        glass.frame = NSRect(x: 0, y: 0, width: width, height: 150)
        let panel = InteractiveSuggestionPanel(
            contentRect: glass.frame,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        configure(panel)
        panel.contentView = glass
        return panel
    }

    // MARK: - Writing

    private var language: (name: String, identifier: String) {
        let saved = UserDefaults.standard.string(forKey: "translateLanguage")
        return PoshTranslator.languages.first(where: { $0.identifier == saved }) ?? PoshTranslator.languages[0]
    }

    private var cacheKey: String {
        switch tab {
        case .improve: "improve"
        case .rephrase: "rephrase"
        case .translate: "translate:\(language.identifier)"
        case .more: "more:\(moreStyle)"
        }
    }

    private func nothingToOffer(_ style: RewriteStyle) -> String {
        style == .polish ? "Nothing to put right here: it already reads well." : "Nothing different to suggest this time."
    }

    /// Fills the card for the tab on show: at once from PoshEnglish's own
    /// rules, then with what Apple Intelligence writes on this Mac.
    private func load() {
        request += 1
        let ticket = request
        offerIndex = 0
        message = ""
        isWorking = false
        let key = cacheKey
        if let cached = cache[key] {
            offers = cached
            render()
            return
        }
        offers = []
        let passage = text
        let tone = tone

        if tab == .translate {
            let language = language
            isWorking = true
            message = "Translating to \(language.name)…"
            render()
            Task { @MainActor in
                let translated = await PoshTranslator.translate(passage, to: language.identifier)
                guard ticket == self.request else { return }
                self.isWorking = false
                if let translated {
                    self.message = ""
                    self.offers = [Offer(text: translated, note: "Translated to \(language.name) on this Mac")]
                    self.cache[key] = self.offers
                } else {
                    self.message = "\(language.name) has to be downloaded once: System Settings → General → "
                        + "Language & Region → Translation Languages."
                }
                self.render()
            }
            return
        }

        let style: RewriteStyle
        switch tab {
        case .improve: style = .polish
        case .rephrase: style = .rephrase
        default: style = moreStyle
        }
        // Shorter has to mean shorter: no courtesies are added on the way.
        let instant = style == .shorten
            ? analyser.transform(passage, mode: style.mode)
            : RewriteEngine.byRules(passage, style: style, tone: tone)
        func suits(_ wording: String) -> Bool {
            wording != passage && (style != .shorten || wording.count < passage.count)
        }
        let byRules = suits(instant)
            ? Offer(text: instant, note: style == .polish ? "Corrected" : style.label)
            : nil
        guard AppleIntelligence.isAvailable, passage.count <= AppleIntelligence.longestPassage else {
            // Without the model, PoshEnglish's own rules do the work.
            offers = byRules.map { [$0] } ?? []
            message = offers.isEmpty ? nothingToOffer(style) : ""
            cache[key] = offers
            render()
            return
        }
        // With the model to hand, its careful version is worth a moment's
        // wait for a sentence or two. A longer passage shows what the rules
        // made of it meanwhile.
        isWorking = true
        if style == .polish, analyser.sentenceRanges(in: passage).count > 2, let byRules {
            offers = [byRules]
        } else {
            message = style == .polish ? "Checking with Apple Intelligence…" : "Apple Intelligence is writing…"
        }
        render()
        Task { @MainActor in
            if style == .polish {
                // A careful proofread first, which keeps to your own words.
                let checked = await self.proofread(instant, ticket: ticket)
                guard ticket == self.request else { return }
                let note = "Corrected, and checked by Apple Intelligence"
                if let checked, checked != passage {
                    let offer = Offer(text: checked, note: note)
                    if self.offers.isEmpty {
                        self.offers.append(offer)
                    } else {
                        self.offers[0] = offer
                    }
                } else if self.offers.isEmpty, let byRules {
                    self.offers.append(Offer(text: byRules.text, note: note))
                }
                if !self.offers.isEmpty {
                    self.message = ""
                    self.render()
                }
            }
            let rewrites = await AppleIntelligence.alternatives(for: passage, style: style, tone: tone)
            guard ticket == self.request else { return }
            let note = style == .polish ? "Polished by Apple Intelligence" : "\(style.label), by Apple Intelligence"
            for rewrite in rewrites where suits(rewrite) && !self.offers.contains(where: { $0.text == rewrite }) {
                self.offers.append(Offer(text: rewrite, note: note))
            }
            if self.offers.isEmpty, let byRules {
                self.offers.append(byRules)
            }
            self.isWorking = false
            self.message = self.offers.isEmpty ? self.nothingToOffer(style) : ""
            self.cache[key] = self.offers
            self.render()
        }
    }

    /// Proofreads each sentence in turn. Nil when nothing needed changing.
    private func proofread(_ passage: String, ticket: Int) async -> String? {
        let source = passage as NSString
        let ranges = analyser.sentenceRanges(in: passage)
        guard !ranges.isEmpty, ranges.count <= 8 else { return nil }
        let result = NSMutableString(string: passage)
        var changed = false
        for range in ranges.reversed() {
            let sentence = source.substring(with: range)
            guard sentence.count >= 8, sentence.count <= 400 else { continue }
            guard var corrected = await AppleIntelligence.proofread(sentence) else { continue }
            guard ticket == request else { return nil }
            // No full stop is added to words that were selected without one.
            if let last = sentence.last, !".!?…".contains(last), let end = corrected.last, ".!?".contains(end) {
                corrected.removeLast()
            }
            guard corrected != sentence else { continue }
            result.replaceCharacters(in: range, with: corrected)
            changed = true
        }
        return changed ? result as String : nil
    }

    /// The wording, with the words that are new set in bold.
    private func styled(_ wording: String) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineSpacing = 2
        let styled = NSMutableAttributedString(string: wording, attributes: [
            .font: NSFont.systemFont(ofSize: 14),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph
        ])
        guard tab != .translate, wording.count <= 1_500,
              wording.split(separator: " ").count >= 2 else { return styled }
        for range in SentenceDiff.changedRanges(from: text, to: wording) where NSMaxRange(range) <= styled.length {
            styled.addAttributes([.font: NSFont.systemFont(ofSize: 14, weight: .bold)], range: range)
        }
        return styled
    }

    private func render() {
        guard cardPanel != nil else { return }
        for button in tabButtons {
            button.isChosen = button.tag == tab.rawValue
        }
        optionsRow.isHidden = tab != .translate && tab != .more
        languagePopUp.isHidden = tab != .translate
        for button in styleButtons {
            button.isHidden = tab != .more
            button.isChosen = SelectionAssist.styles[button.tag].style == moreStyle
        }

        if let wording {
            wordingView.show(styled(wording), clickable: true, hint: offers[offerIndex].note)
        } else {
            wordingView.show(NSAttributedString(string: message, attributes: [
                .font: NSFont.systemFont(ofSize: 13),
                .foregroundColor: NSColor.secondaryLabelColor
            ]), clickable: false)
        }
        wordingView.isHidden = wording == nil && message.isEmpty
        if wording != nil, PoshSettings.shared.popUpNotes {
            noteLabel.stringValue = offers[offerIndex].note + (tab == .translate ? "" : ". Do read it through.")
        } else {
            noteLabel.stringValue = ""
        }
        noteLabel.isHidden = noteLabel.stringValue.isEmpty
        // A small turning arc is all that says more is on the way.
        turnSpinner()
        copyTicket += 1
        setCopyIcon(done: false)
        copyButton.isHidden = wording == nil
        reviseButton.isHidden = onRevise == nil
        let paging = offers.count > 1
        previousButton.isHidden = !paging
        nextButton.isHidden = !paging
        pagerLabel.isHidden = !paging
        pagerLabel.stringValue = "\(offerIndex + 1) of \(offers.count)"
        footer.isHidden = !paging && !isWorking && wording == nil && onRevise == nil
        resize()
    }

    /// Shows the arc while there is writing going on. It is set turning
    /// afresh each time, since a turn begun while the card was off screen
    /// is not kept.
    private func turnSpinner() {
        spinner.isHidden = !isWorking
        spinner.isSpinning = false
        spinner.isSpinning = isWorking
    }

    private func resize() {
        guard let cardPanel, let root else { return }
        root.layoutSubtreeIfNeeded()
        let size = NSSize(width: width, height: max(96, root.fittingSize.height))
        if abs(cardPanel.frame.height - size.height) > 0.5 {
            cardPanel.setContentSize(size)
        }
        placeCard()
    }

    // MARK: - Actions

    @objc private func tabPressed(_ sender: NSButton) {
        guard let chosen = Tab(rawValue: sender.tag), chosen != tab else { return }
        choose(chosen)
    }

    @objc private func stylePressed(_ sender: NSButton) {
        guard SelectionAssist.styles.indices.contains(sender.tag) else { return }
        let style = SelectionAssist.styles[sender.tag].style
        guard style != moreStyle else { return }
        moreStyle = style
        load()
    }

    @objc private func languageChosen() {
        let index = languagePopUp.indexOfSelectedItem
        guard PoshTranslator.languages.indices.contains(index) else { return }
        UserDefaults.standard.set(PoshTranslator.languages[index].identifier, forKey: "translateLanguage")
        load()
    }

    @objc private func previousPressed() {
        guard offers.count > 1 else { return }
        offerIndex = (offerIndex + offers.count - 1) % offers.count
        render()
    }

    @objc private func nextPressed() {
        guard offers.count > 1 else { return }
        offerIndex = (offerIndex + 1) % offers.count
        render()
    }

    @objc private func copyPressed() {
        guard let wording else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(wording, forType: .string)
        // The button itself says it is done: a tick for a moment.
        copyTicket += 1
        let ticket = copyTicket
        setCopyIcon(done: true)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1_300))
            guard let self, ticket == self.copyTicket else { return }
            self.setCopyIcon(done: false)
        }
    }

    private func setCopyIcon(done: Bool) {
        let label = done ? "Copied" : "Copy"
        copyButton.image = NSImage(systemSymbolName: done ? "checkmark" : "doc.on.doc", accessibilityDescription: label)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11.5, weight: .medium))
        copyButton.contentTintColor = done ? PoshTheme.glyph : .secondaryLabelColor
        copyButton.toolTip = label
    }

    @objc private func revisePressed() {
        let words = text
        let handler = onRevise
        withdraw()
        handler?(words)
    }
}

/// The suggested wording in the selection card. The wording is the button:
/// it lights up under the pointer, and a click puts it in place of the
/// selected words. While there is only a message to show, such as
/// "Translating…", it is plain text and does nothing.
@MainActor
final class WordingView: NSView {
    var onClick: (() -> Void)?

    /// False while there is only a message on show.
    private(set) var isClickable = false

    private let label = NSTextField(wrappingLabelWithString: "")
    /// The room around the words: more for a wording, which sits in a box.
    private var margins: [NSLayoutConstraint] = []
    private var trackingArea: NSTrackingArea?
    private var isHovered = false {
        didSet {
            if oldValue != isHovered {
                needsDisplay = true
            }
        }
    }
    private var isPressed = false {
        didSet {
            if oldValue != isPressed {
                needsDisplay = true
            }
        }
    }

    init(width: CGFloat) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        label.isSelectable = false
        label.maximumNumberOfLines = 14
        label.cell?.truncatesLastVisibleLine = true
        label.preferredMaxLayoutWidth = width - 22
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        addSubview(label)
        margins = [
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 11),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8)
        ]
        NSLayoutConstraint.activate(margins + [
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -11),
            widthAnchor.constraint(equalToConstant: width)
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Shows a wording to click, or a message that is not for clicking.
    /// - Parameter hint: Where the wording came from, for its tooltip.
    func show(_ words: NSAttributedString, clickable: Bool, hint: String = "") {
        label.attributedStringValue = words
        isClickable = clickable
        // A message is plain text in line with the tabs; a wording sits in its box.
        margins[0].constant = clickable ? 11 : 1
        margins[1].constant = clickable ? 8 : 2
        margins[2].constant = clickable ? -8 : -2
        if clickable {
            toolTip = hint.isEmpty ? "Click to use this wording" : "\(hint). Click to use it."
        } else {
            toolTip = nil
        }
        setAccessibilityRole(clickable ? .button : .staticText)
        setAccessibilityLabel(clickable ? "Accept: \(words.string)" : words.string)
        isPressed = false
        if clickable, let window {
            // The pointer may already be resting where the wording appears.
            isHovered = bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
        } else {
            isHovered = false
        }
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    /// Lets go of the words.
    func clear() {
        show(NSAttributedString(string: ""), clickable: false)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isClickable, let superview else { return nil }
        return bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = isClickable
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = isClickable
    }

    override func mouseDragged(with event: NSEvent) {
        guard isClickable else { return }
        isPressed = bounds.contains(convert(event.locationInWindow, from: nil))
    }

    // Used on mouse-up, so a press that drifts off the wording does nothing.
    override func mouseUp(with event: NSEvent) {
        let wasPressed = isPressed
        isPressed = false
        guard isClickable, wasPressed, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onClick?()
    }

    override func resetCursorRects() {
        if isClickable {
            addCursorRect(bounds, cursor: .pointingHand)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        guard isClickable else { return false }
        onClick?()
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard isClickable else { return }
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 9, yRadius: 9)
        let strength: CGFloat = isPressed ? 0.42 : (isHovered ? 0.28 : 0.13)
        PoshTheme.seaGlass.withAlphaComponent(strength).setFill()
        shape.fill()
    }
}

/// The small tab that appears beside selected words. Click it to open the card.
@MainActor
final class SelectionHandleView: NSView {
    var onClick: (() -> Void)?

    var isOpen = false {
        didSet {
            if oldValue != isOpen {
                needsDisplay = true
            }
        }
    }

    private var isPressed = false {
        didSet { needsDisplay = true }
    }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 26, height: 28))
        toolTip = "Improve, rephrase or translate the selected words"
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Improve the selected words")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
    }

    override func mouseUp(with event: NSEvent) {
        guard isPressed else { return }
        isPressed = false
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            onClick?()
        }
    }

    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let body = bounds.insetBy(dx: 3, dy: 2)
        let shape = NSBezierPath(roundedRect: body, xRadius: 7, yRadius: 7)
        (isPressed ? PoshTheme.seaGlassDeep : PoshTheme.seaGlass).setFill()
        shape.fill()
        NSColor.white.withAlphaComponent(0.45).setStroke()
        shape.lineWidth = 1
        shape.stroke()

        if isOpen {
            // Open: a chevron, to fold the card away again.
            let chevron = NSBezierPath()
            chevron.move(to: NSPoint(x: body.midX - 4, y: body.midY + 2))
            chevron.line(to: NSPoint(x: body.midX, y: body.midY - 2))
            chevron.line(to: NSPoint(x: body.midX + 4, y: body.midY + 2))
            chevron.lineWidth = 1.8
            chevron.lineCapStyle = .round
            chevron.lineJoinStyle = .round
            NSColor.white.setStroke()
            chevron.stroke()
        } else {
            let mark = NSRect(x: body.midX - 8, y: body.midY - 8, width: 16, height: 16)
            PoshGlyph.stroke(in: mark, color: .white)
        }
    }
}

/// A word to click: a tab along the top of the card, or one of a few choices.
@MainActor
final class SelectionOptionButton: NSButton {
    enum Kind {
        case tab
        case chip
    }

    private let kind: Kind

    var isChosen = false {
        didSet {
            if oldValue != isChosen {
                needsDisplay = true
            }
        }
    }

    init(title: String, kind: Kind) {
        self.kind = kind
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var pointSize: CGFloat {
        kind == .tab ? 13 : 11.5
    }

    /// Sized for the bold form, so choosing one does not shift its neighbours.
    override var intrinsicContentSize: NSSize {
        let bold = NSFont.systemFont(ofSize: pointSize, weight: .semibold)
        let wide = ceil((title as NSString).size(withAttributes: [.font: bold]).width)
        return kind == .tab ? NSSize(width: wide + 2, height: 28) : NSSize(width: wide + 20, height: 22)
    }

    override func draw(_ dirtyRect: NSRect) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: pointSize, weight: isChosen ? .semibold : .regular),
            .foregroundColor: isChosen ? NSColor.labelColor : NSColor.secondaryLabelColor
        ]
        let size = (title as NSString).size(withAttributes: attributes)
        let origin = NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2)
        switch kind {
        case .tab:
            if isChosen {
                // A short rule under the tab on show.
                let y = isFlipped ? bounds.maxY - 2 : 0
                PoshTheme.seaGlass.setFill()
                NSBezierPath(
                    roundedRect: NSRect(x: 0, y: y, width: bounds.width, height: 2),
                    xRadius: 1,
                    yRadius: 1
                ).fill()
            }
        case .chip:
            let shape = NSBezierPath(
                roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                xRadius: bounds.height / 2,
                yRadius: bounds.height / 2
            )
            if isChosen {
                PoshTheme.seaGlass.withAlphaComponent(0.26).setFill()
                shape.fill()
            } else {
                NSColor.separatorColor.setStroke()
                shape.lineWidth = 1
                shape.stroke()
            }
        }
        (title as NSString).draw(at: origin, withAttributes: attributes)
    }
}
