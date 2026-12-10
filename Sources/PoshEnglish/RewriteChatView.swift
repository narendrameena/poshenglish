import AppKit
import AVFAudio
import PoshEnglishCore

/// A view whose origin is at the top left, so a conversation grows downwards.
private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// One piece of work for the engine.
private enum RewriteJob {
    /// Rewrite what was typed or pasted.
    case polish(String)
    /// Rework an earlier answer.
    case restyle(String, RewriteStyle)
    case translate(String, name: String, identifier: String)
    /// Write something from a description of what is needed.
    case compose(String)
}

/// What you typed or pasted, shown on the right.
@MainActor
private final class UserBubbleView: NSView {
    private let label: NSTextField

    func applyTheme() {
        label.textColor = PoshTheme.ink
    }

    init(text: String, width: CGFloat) {
        label = NSTextField(wrappingLabelWithString: text)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let bubble = TintedView(themed: { PoshTheme.bubble })
        bubble.layer?.cornerRadius = 16
        bubble.layer?.cornerCurve = .continuous
        bubble.translatesAutoresizingMaskIntoConstraints = false

        label.font = .systemFont(ofSize: 14)
        label.textColor = PoshTheme.ink
        label.isSelectable = true
        label.maximumNumberOfLines = 12
        label.cell?.truncatesLastVisibleLine = true
        label.preferredMaxLayoutWidth = width * 0.78 - 28
        label.translatesAutoresizingMaskIntoConstraints = false
        label.toolTip = text.count > 600 ? "The whole of what you pasted is being rewritten." : nil

        bubble.addSubview(label)
        addSubview(bubble)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: width),
            bubble.trailingAnchor.constraint(equalTo: trailingAnchor),
            bubble.topAnchor.constraint(equalTo: topAnchor),
            bubble.bottomAnchor.constraint(equalTo: bottomAnchor),
            bubble.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: width * 0.22),
            label.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: 14),
            label.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -14),
            label.topAnchor.constraint(equalTo: bubble.topAnchor, constant: 9),
            label.bottomAnchor.constraint(equalTo: bubble.bottomAnchor, constant: -10)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// One answer: the rewritten text set for reading, with a row of things to
/// do with it underneath.
@MainActor
private final class ReplyView: NSView {
    enum Action {
        case copy
        case again
        case restyle(RewriteStyle)
        case translate(name: String, identifier: String)
        case listen
    }

    var onAction: ((Action) -> Void)?
    /// How to produce this answer again.
    let job: RewriteJob
    private(set) var text = ""

    private let source: String
    private let heading: NSTextField
    private let body = NSTextField(wrappingLabelWithString: "")
    private let spinner = NSProgressIndicator()
    private let status = NSTextField(labelWithString: "Writing on this Mac…")
    private let progress = NSStackView()
    private let actions = NSStackView()
    private let note = NSTextField(wrappingLabelWithString: "")
    private var copyButton: NSButton?
    private var changesButton: NSButton?
    private var showsChanges = false

    /// - Parameters:
    ///   - source: The text this answer was made from, for "show what changed".
    ///   - refinements: Whether Shorter, Friendlier and the like make sense here.
    init(caption: String, job: RewriteJob, source: String, width: CGFloat, refinements: Bool) {
        self.job = job
        self.source = source
        heading = NSTextField(labelWithString: caption)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        heading.font = .systemFont(ofSize: 11, weight: .semibold)
        heading.textColor = PoshTheme.accentText

        body.isSelectable = true
        body.allowsEditingTextAttributes = true
        body.preferredMaxLayoutWidth = width
        body.isHidden = true

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isIndeterminate = true
        spinner.startAnimation(nil)
        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor
        progress.orientation = .horizontal
        progress.spacing = 8
        progress.addArrangedSubview(spinner)
        progress.addArrangedSubview(status)

        actions.orientation = .horizontal
        actions.spacing = 2
        actions.isHidden = true
        let copy = ReplyView.button("Copy", symbol: "doc.on.doc", target: self, action: #selector(copyPressed))
        copyButton = copy
        actions.addArrangedSubview(copy)
        actions.addArrangedSubview(
            ReplyView.button("Try again", symbol: "arrow.clockwise", target: self, action: #selector(againPressed))
        )
        if refinements {
            actions.addArrangedSubview(
                ReplyView.button("Read aloud", symbol: "speaker.wave.2", target: self, action: #selector(listenPressed))
            )
            let changes = ReplyView.button(
                "Show what changed",
                symbol: "highlighter",
                target: self,
                action: #selector(changesPressed)
            )
            changesButton = changes
            actions.addArrangedSubview(changes)
            actions.setCustomSpacing(12, after: changes)
            for (index, title) in ["Shorter", "Friendlier", "More formal"].enumerated() {
                let chip = ReplyView.button(title, symbol: nil, target: self, action: #selector(restylePressed(_:)))
                chip.tag = index
                actions.addArrangedSubview(chip)
            }
            actions.addArrangedSubview(
                ReplyView.button("Translate", symbol: nil, target: self, action: #selector(translatePressed(_:)))
            )
        }

        note.font = .systemFont(ofSize: 11)
        note.textColor = .tertiaryLabelColor
        note.preferredMaxLayoutWidth = width
        note.isHidden = true

        let stack = NSStackView(views: [heading, body, progress, actions, note])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 7
        stack.setCustomSpacing(4, after: actions)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: width),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func applyTheme() {
        heading.textColor = PoshTheme.accentText
        if showsChanges {
            changesButton?.contentTintColor = PoshTheme.accentText
        }
        render()
    }

    /// Shows the answer so far while the rest is still being written.
    func showProgress(_ partial: String) {
        text = partial
        render()
    }

    func finish(_ final: String, note message: String) {
        text = final
        render()
        progress.isHidden = true
        spinner.stopAnimation(nil)
        actions.isHidden = false
        note.stringValue = message
        note.isHidden = message.isEmpty
        // Marking the changes word by word only makes sense for shortish pieces.
        changesButton?.isHidden = source.isEmpty
            || final.split(separator: " ").count > 380
            || source.split(separator: " ").count > 380
    }

    func fail(_ message: String) {
        progress.isHidden = true
        spinner.stopAnimation(nil)
        note.stringValue = message
        note.textColor = .secondaryLabelColor
        note.isHidden = false
        actions.isHidden = text.isEmpty
    }

    private func render() {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        paragraph.paragraphSpacing = 8
        let styled = NSMutableAttributedString(string: text, attributes: [
            .font: PoshTheme.readingFont,
            .foregroundColor: PoshTheme.ink,
            .paragraphStyle: paragraph
        ])
        if showsChanges {
            for range in SentenceDiff.changedRanges(from: source, to: text) where NSMaxRange(range) <= styled.length {
                styled.addAttribute(
                    .backgroundColor,
                    value: PoshTheme.second.withAlphaComponent(0.26),
                    range: range
                )
            }
        }
        body.attributedStringValue = styled
        body.isHidden = text.isEmpty
    }

    @objc private func copyPressed() {
        onAction?(.copy)
        copyButton?.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "Copied")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
            self?.copyButton?.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "Copy")
        }
    }

    @objc private func againPressed() {
        onAction?(.again)
    }

    @objc private func listenPressed() {
        onAction?(.listen)
    }

    @objc private func changesPressed() {
        showsChanges.toggle()
        changesButton?.contentTintColor = showsChanges ? PoshTheme.accentText : .secondaryLabelColor
        changesButton?.toolTip = showsChanges ? "Hide what changed" : "Show what changed"
        render()
    }

    @objc private func restylePressed(_ sender: NSButton) {
        let styles: [RewriteStyle] = [.shorten, .friendlier, .moreFormal]
        guard styles.indices.contains(sender.tag) else { return }
        onAction?(.restyle(styles[sender.tag]))
    }

    @objc private func translatePressed(_ sender: NSButton) {
        let menu = NSMenu()
        for (index, language) in PoshTranslator.languages.enumerated() {
            let item = NSMenuItem(title: language.name, action: #selector(languageChosen(_:)), keyEquivalent: "")
            item.tag = index
            item.target = self
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func languageChosen(_ sender: NSMenuItem) {
        guard PoshTranslator.languages.indices.contains(sender.tag) else { return }
        let language = PoshTranslator.languages[sender.tag]
        onAction?(.translate(name: language.name, identifier: language.identifier))
    }

    /// A quiet button that shows its outline only under the pointer. With a
    /// symbol it is an icon and the title becomes its tooltip.
    private static func button(_ title: String, symbol: String?, target: AnyObject, action: Selector) -> NSButton {
        let button: NSButton
        if let symbol, let image = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
            button = NSButton(image: image, target: target, action: action)
            button.toolTip = title
            button.setAccessibilityLabel(title)
        } else {
            button = NSButton(title: title, target: target, action: action)
            button.font = .systemFont(ofSize: 12)
        }
        button.bezelStyle = .accessoryBarAction
        button.showsBorderOnlyWhileMouseInside = true
        button.contentTintColor = .secondaryLabelColor
        button.controlSize = .regular
        return button
    }
}

/// The Rewrite tab. Type or paste anything, press Return, and it comes back
/// in polite British English, written on this Mac by Apple Intelligence (the
/// model that also powers Siri). Nothing typed here is saved.
@MainActor
final class RewriteChatView: NSView, NSTextViewDelegate {
    enum Mode: Int {
        case rewrite
        case compose
    }

    private let column: CGFloat = 680
    private let settings = PoshSettings.shared

    private let scroll = NSScrollView()
    private let page = FlippedView()
    private let thread = NSStackView()
    private let welcome = NSStackView()
    private let composer = GlassPane(cornerRadius: 20) {
        PoshTheme.field.withAlphaComponent(0.62)
    }
    private let welcomeTitle = NSTextField(labelWithString: "")
    private let input = NSTextView(usingTextLayoutManager: false)
    private let inputScroll = NSScrollView()
    private let placeholder = PassthroughLabel(labelWithString: "")
    private let modePicker = NSPopUpButton(frame: .zero, pullsDown: false)
    private let tonePicker = NSPopUpButton(frame: .zero, pullsDown: false)
    private let sendButton = NSButton()
    private let clearButton = NSButton()
    private let footnote = NSTextField(labelWithString: "")
    private var inputHeight: NSLayoutConstraint?

    private var task: Task<Void, Never>?
    private var generation = 0
    private lazy var speaker = AVSpeechSynthesizer()
    private var hasSpoken = false

    init() {
        super.init(frame: .zero)
        build()
        refreshEngineNote()
        refreshControls()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Called from elsewhere

    /// Puts the cursor in the message box.
    func focusInput() {
        window?.makeFirstResponder(input)
        refreshEngineNote()
    }

    /// Rewrites `text` as though it had been typed and sent.
    func submit(_ text: String, mode: Mode = .rewrite) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, task == nil else { return }
        thread.addArrangedSubview(UserBubbleView(text: trimmed, width: column))
        guard trimmed.count <= RewriteEngine.longestText else {
            let reply = ReplyView(caption: "Too long", job: .polish(""), source: "", width: column, refinements: false)
            reply.fail("That is rather a lot in one go. Up to \(RewriteEngine.longestText) characters at a time, please.")
            show(reply)
            return
        }
        switch mode {
        case .rewrite:
            run(.polish(trimmed), caption: selectedTone.displayName, source: trimmed)
        case .compose:
            run(.compose(trimmed), caption: "Written for you", source: "")
        }
    }

    /// Dresses the tab in the current theme.
    func applyTheme() {
        welcomeTitle.font = PoshTheme.titleFont(28)
        welcomeTitle.textColor = PoshTheme.ink
        input.insertionPointColor = PoshTheme.accentText
        sendButton.contentTintColor = PoshTheme.second
        composer.refresh()
        for view in thread.arrangedSubviews {
            (view as? UserBubbleView)?.applyTheme()
            (view as? ReplyView)?.applyTheme()
        }
    }

    // MARK: - Layout

    private func build() {
        // The conversation.
        thread.orientation = .vertical
        thread.alignment = .leading
        thread.spacing = 18
        thread.translatesAutoresizingMaskIntoConstraints = false
        page.translatesAutoresizingMaskIntoConstraints = false
        page.addSubview(thread)

        scroll.contentView = FlippedClipView()
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        scroll.documentView = page

        // The greeting shown before anything has been sent.
        let hour = Calendar.current.component(.hour, from: Date())
        let greeting = hour < 12 ? "Good morning." : (hour < 18 ? "Good afternoon." : "Good evening.")
        let title = welcomeTitle
        title.stringValue = "\(greeting) What shall we polish?"
        title.font = PoshTheme.titleFont(28)
        title.textColor = PoshTheme.ink
        let subtitle = NSTextField(labelWithString: "Type or paste anything below. It comes back in polite British English.")
        subtitle.font = .systemFont(ofSize: 13)
        subtitle.textColor = .secondaryLabelColor
        let examples = NSStackView()
        examples.orientation = .horizontal
        examples.spacing = 8
        for example in [
            "send me the report asap",
            "i cant come to the meeting tomorow",
            "tell him his work is not good enough"
        ] {
            let chip = NSButton(title: example, target: self, action: #selector(examplePressed(_:)))
            chip.bezelStyle = .accessoryBar
            chip.font = .systemFont(ofSize: 12)
            chip.toolTip = "Try this one"
            examples.addArrangedSubview(chip)
        }
        welcome.orientation = .vertical
        welcome.alignment = .centerX
        welcome.spacing = 10
        welcome.addArrangedSubview(title)
        welcome.addArrangedSubview(subtitle)
        welcome.addArrangedSubview(examples)
        welcome.setCustomSpacing(18, after: subtitle)

        // The message box: a sheet of glass.
        input.isRichText = false
        input.font = .systemFont(ofSize: 14)
        input.textColor = .labelColor
        input.insertionPointColor = PoshTheme.accentText
        input.drawsBackground = false
        input.allowsUndo = true
        input.isContinuousSpellCheckingEnabled = false
        input.isAutomaticSpellingCorrectionEnabled = false
        input.isGrammarCheckingEnabled = false
        input.isAutomaticQuoteSubstitutionEnabled = false
        input.isAutomaticDashSubstitutionEnabled = false
        input.textContainerInset = NSSize(width: 0, height: 4)
        input.isVerticallyResizable = true
        input.isHorizontallyResizable = false
        input.autoresizingMask = [.width]
        input.minSize = .zero
        input.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        input.textContainer?.widthTracksTextView = true
        input.frame = NSRect(x: 0, y: 0, width: column - 32, height: 26)
        input.delegate = self
        input.setAccessibilityLabel("Text to rewrite")
        inputScroll.documentView = input
        inputScroll.drawsBackground = false
        inputScroll.borderType = .noBorder
        inputScroll.hasVerticalScroller = true
        inputScroll.autohidesScrollers = true
        inputScroll.scrollerStyle = .overlay

        placeholder.font = .systemFont(ofSize: 14)
        placeholder.textColor = .tertiaryLabelColor
        placeholder.lineBreakMode = .byTruncatingTail

        modePicker.addItems(withTitles: ["Rewrite", "Write it for me"])
        modePicker.target = self
        modePicker.action = #selector(modeChanged)
        modePicker.toolTip = "Rewrite what you paste, or describe what you need and have it written"
        tonePicker.addItems(withTitles: WritingTone.allCases.map(\.displayName))
        tonePicker.selectItem(at: WritingTone.allCases.firstIndex(of: settings.tone) ?? 0)
        tonePicker.toolTip = "The manner to write in"
        for picker in [modePicker, tonePicker] {
            picker.isBordered = false
            picker.font = .systemFont(ofSize: 12)
            picker.contentTintColor = .secondaryLabelColor
        }

        sendButton.isBordered = false
        sendButton.imagePosition = .imageOnly
        sendButton.contentTintColor = PoshTheme.second
        sendButton.target = self
        sendButton.action = #selector(sendPressed)

        let tools = NSStackView(views: [modePicker, tonePicker, SpacerView(), sendButton])
        tools.orientation = .horizontal
        tools.distribution = .fill
        tools.alignment = .centerY
        tools.spacing = 6

        clearButton.image = NSImage(systemSymbolName: "square.and.pencil", accessibilityDescription: "Start afresh")
        clearButton.bezelStyle = .accessoryBarAction
        clearButton.showsBorderOnlyWhileMouseInside = true
        clearButton.contentTintColor = .secondaryLabelColor
        clearButton.toolTip = "Start afresh"
        clearButton.target = self
        clearButton.action = #selector(clearPressed)
        clearButton.isHidden = true

        footnote.font = .systemFont(ofSize: 11)
        footnote.textColor = .tertiaryLabelColor
        footnote.alignment = .center
        footnote.lineBreakMode = .byTruncatingTail

        for view in [inputScroll, placeholder, tools] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            composer.content.addSubview(view)
        }
        for view in [scroll, welcome, composer, footnote, clearButton] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        let height = inputScroll.heightAnchor.constraint(equalToConstant: 26)
        inputHeight = height
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: composer.topAnchor, constant: -10),

            page.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            page.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            page.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            thread.topAnchor.constraint(equalTo: page.topAnchor, constant: 18),
            thread.centerXAnchor.constraint(equalTo: page.centerXAnchor),
            thread.widthAnchor.constraint(equalToConstant: column),
            thread.bottomAnchor.constraint(equalTo: page.bottomAnchor, constant: -18),

            welcome.centerXAnchor.constraint(equalTo: centerXAnchor),
            welcome.centerYAnchor.constraint(equalTo: scroll.centerYAnchor, constant: 10),

            composer.centerXAnchor.constraint(equalTo: centerXAnchor),
            composer.widthAnchor.constraint(equalToConstant: column),
            composer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -32),

            inputScroll.topAnchor.constraint(equalTo: composer.topAnchor, constant: 10),
            inputScroll.leadingAnchor.constraint(equalTo: composer.leadingAnchor, constant: 16),
            inputScroll.trailingAnchor.constraint(equalTo: composer.trailingAnchor, constant: -16),
            height,
            placeholder.leadingAnchor.constraint(equalTo: inputScroll.leadingAnchor, constant: 5),
            placeholder.trailingAnchor.constraint(lessThanOrEqualTo: inputScroll.trailingAnchor),
            placeholder.topAnchor.constraint(equalTo: inputScroll.topAnchor, constant: 4),
            tools.topAnchor.constraint(equalTo: inputScroll.bottomAnchor, constant: 6),
            tools.leadingAnchor.constraint(equalTo: composer.leadingAnchor, constant: 10),
            tools.trailingAnchor.constraint(equalTo: composer.trailingAnchor, constant: -10),
            tools.bottomAnchor.constraint(equalTo: composer.bottomAnchor, constant: -8),
            tools.heightAnchor.constraint(equalToConstant: 28),

            footnote.centerXAnchor.constraint(equalTo: centerXAnchor),
            footnote.widthAnchor.constraint(lessThanOrEqualToConstant: column),
            footnote.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),

            clearButton.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 6),
            clearButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16)
        ])
    }

    private var selectedTone: WritingTone {
        let index = tonePicker.indexOfSelectedItem
        return WritingTone.allCases.indices.contains(index) ? WritingTone.allCases[index] : .poshPolite
    }

    private var mode: Mode {
        Mode(rawValue: modePicker.indexOfSelectedItem) ?? .rewrite
    }

    /// Says plainly which engine is at work.
    private func refreshEngineNote() {
        footnote.stringValue = AppleIntelligence.isAvailable
            ? "Written on this Mac by Apple Intelligence, the model behind Siri. Nothing is sent anywhere or saved."
            : "Apple Intelligence is off, so the built-in rules are doing the rewriting. Turn it on in System Settings → Apple Intelligence & Siri."
    }

    private func refreshControls() {
        let busy = task != nil
        let symbol = busy ? "stop.circle.fill" : "arrow.up.circle.fill"
        let label = busy ? "Stop" : "Send"
        sendButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 22, weight: .regular))
        sendButton.toolTip = busy ? "Stop" : "Send (Return)"
        sendButton.isEnabled = busy || !input.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        placeholder.isHidden = !input.string.isEmpty
        placeholder.stringValue = mode == .compose
            ? "Describe what you need, such as: a note thanking Priya for the report"
            : "Type or paste anything to rewrite in polite British English"
        welcome.isHidden = !thread.arrangedSubviews.isEmpty
        clearButton.isHidden = thread.arrangedSubviews.isEmpty
    }

    /// The message box grows with what is typed, up to a point, then scrolls.
    private func resizeInput() {
        guard let container = input.textContainer, let manager = input.layoutManager else { return }
        manager.ensureLayout(for: container)
        let used = manager.usedRect(for: container).height + input.textContainerInset.height * 2
        inputHeight?.constant = min(190, max(26, ceil(used)))
    }

    private func scrollToEnd() {
        layoutSubtreeIfNeeded()
        let overflow = page.frame.height - scroll.contentView.bounds.height
        scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, overflow)))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func show(_ reply: ReplyView) {
        thread.addArrangedSubview(reply)
        refreshControls()
        scrollToEnd()
    }

    // MARK: - Typing

    func textDidChange(_ notification: Notification) {
        resizeInput()
        refreshControls()
    }

    /// Return sends; Shift-Return or Option-Return starts a new line.
    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
        let flags = NSApp.currentEvent?.modifierFlags ?? []
        if flags.contains(.shift) || flags.contains(.option) {
            textView.insertNewlineIgnoringFieldEditor(nil)
        } else {
            sendPressed()
        }
        return true
    }

    // MARK: - Buttons

    @objc private func sendPressed() {
        if task != nil {
            stop()
            return
        }
        let text = input.string
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        input.string = ""
        resizeInput()
        submit(text, mode: mode)
        refreshControls()
    }

    @objc private func modeChanged() {
        refreshControls()
    }

    @objc private func examplePressed(_ sender: NSButton) {
        submit(sender.title)
    }

    @objc private func clearPressed() {
        stop()
        if hasSpoken {
            speaker.stopSpeaking(at: .immediate)
        }
        thread.arrangedSubviews.forEach { $0.removeFromSuperview() }
        refreshControls()
        focusInput()
    }

    private func stop() {
        guard task != nil else { return }
        task?.cancel()
        task = nil
        generation += 1
        if let reply = thread.arrangedSubviews.last as? ReplyView {
            if reply.text.isEmpty {
                reply.fail("Stopped.")
            } else {
                reply.finish(reply.text, note: "Stopped early.")
            }
        }
        refreshControls()
    }

    private func handle(_ action: ReplyView.Action, from reply: ReplyView) {
        switch action {
        case .copy:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(reply.text, forType: .string)
        case .listen:
            if hasSpoken, speaker.isSpeaking {
                speaker.stopSpeaking(at: .immediate)
            } else {
                let utterance = AVSpeechUtterance(string: reply.text)
                utterance.voice = AVSpeechSynthesisVoice(language: "en-GB")
                hasSpoken = true
                speaker.speak(utterance)
            }
        case .again:
            switch reply.job {
            case .polish(let original):
                run(reply.job, caption: "Another way", source: original)
            case .compose:
                run(reply.job, caption: "Another go", source: "")
            case .restyle(let basis, let style):
                run(reply.job, caption: RewriteChatView.caption(for: style), source: basis)
            case .translate(let basis, let name, _):
                run(reply.job, caption: "In \(name)", source: basis)
            }
        case .restyle(let style):
            run(.restyle(reply.text, style), caption: RewriteChatView.caption(for: style), source: reply.text)
        case .translate(let name, let identifier):
            run(
                .translate(reply.text, name: name, identifier: identifier),
                caption: "In \(name)",
                source: reply.text
            )
        }
    }

    private static func caption(for style: RewriteStyle) -> String {
        switch style {
        case .polish: "Polished"
        case .rephrase: "Another way"
        case .shorten: "Shorter"
        case .friendlier: "Friendlier"
        case .moreFormal: "More formal"
        }
    }

    // MARK: - The work

    private func run(_ job: RewriteJob, caption: String, source: String) {
        guard task == nil else { return }
        var refinements = true
        if case .translate = job {
            refinements = false
        }
        let reply = ReplyView(caption: caption, job: job, source: source, width: column, refinements: refinements)
        reply.onAction = { [weak self, weak reply] action in
            guard let self, let reply else { return }
            self.handle(action, from: reply)
        }
        generation += 1
        let ticket = generation
        let tone = selectedTone
        task = Task { @MainActor [weak self] in
            var text = ""
            var note = ""
            switch job {
            case .polish(let original):
                let outcome = await RewriteEngine.rewrite(original, style: .polish, tone: tone) { partial in
                    guard let self, self.generation == ticket else { return }
                    reply.showProgress(partial)
                    self.scrollToEnd()
                }
                text = outcome.text
                note = RewriteChatView.note(for: outcome, unchanged: outcome.text == original)
            case .restyle(let basis, let style):
                let outcome = await RewriteEngine.rewrite(basis, style: style, tone: tone) { partial in
                    guard let self, self.generation == ticket else { return }
                    reply.showProgress(partial)
                    self.scrollToEnd()
                }
                text = outcome.text
                note = RewriteChatView.note(for: outcome, unchanged: outcome.text == basis)
            case .translate(let basis, let name, let identifier):
                if let translated = await PoshTranslator.translate(basis, to: identifier) {
                    text = translated
                    note = "Translated on this Mac."
                } else {
                    note = "\(name) needs downloading first: System Settings → General → Language & Region → Translation Languages."
                }
            case .compose(let brief):
                if let written = await AppleIntelligence.compose(brief, tone: tone) {
                    text = written
                    note = "Written on this Mac by Apple Intelligence. Do read it through before sending."
                } else {
                    note = AppleIntelligence.isAvailable
                        ? "Apple Intelligence could not write that one. Try describing it differently."
                        : "Writing from a description needs Apple Intelligence, which is switched off on this Mac."
                }
            }
            guard let self, self.generation == ticket else { return }
            if text.isEmpty {
                reply.fail(note)
            } else {
                reply.finish(text, note: note)
            }
            self.task = nil
            self.refreshControls()
            self.scrollToEnd()
        }
        show(reply)
    }

    private static func note(for outcome: RewriteEngine.Outcome, unchanged: Bool) -> String {
        if unchanged {
            return "This already reads well. Nothing to change."
        }
        if outcome.usedModel, outcome.usedRules {
            return "Mostly Apple Intelligence; the built-in rules handled the rest. Do read it through."
        }
        if outcome.usedModel {
            return "Written on this Mac by Apple Intelligence. Do read it through before sending."
        }
        return "Rewritten by the built-in rules, as Apple Intelligence is not available."
    }
}
