import AppKit
import PoshEnglishCore

final class FlippedClipView: NSClipView {
    override var isFlipped: Bool { true }
}

@MainActor
final class DotView: NSView {
    private let tint: NSColor

    init(tint: NSColor, diameter: CGFloat = 8) {
        self.tint = tint
        super.init(frame: NSRect(x: 0, y: 0, width: diameter, height: diameter))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: diameter).isActive = true
        heightAnchor.constraint(equalToConstant: diameter).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        tint.setFill()
        NSBezierPath(ovalIn: bounds).fill()
    }
}

/// The review panel that opens from the floating bar. Kept deliberately spare:
/// a score, the tone, one line of category scores, and the suggestions. Click a
/// replacement to accept it.
@MainActor
final class ReviewPanelController: NSObject {
    var onAccept: ((WritingSuggestion) -> Void)?
    var onDismiss: ((WritingSuggestion) -> Void)?
    var onAcceptAll: (() -> Void)?
    var onPause: (() -> Void)?
    /// Whole-message rewrites.
    var onRewrite: ((RewriteStyle) -> Void)?
    /// Whole-message translation, as (language name, identifier).
    var onTranslate: ((String, String) -> Void)?
    var onNextFeatured: (() -> Void)?

    enum RewriteState {
        case unavailable
        case ready
        case busy
    }

    private var panel: NSPanel?
    private var root: NSStackView?
    private var scrollHeight: NSLayoutConstraint?
    private var anchor = NSRect.zero
    private var field: NSRect?
    private var rewriteState = RewriteState.unavailable
    private let scoreOrb = ClarityOrbView()
    private let toneLabel = NSTextField(labelWithString: "🙂  Neutral")
    private let summaryLabel = NSTextField(labelWithString: "")
    private var chipLabels: [WritingSuggestion.Category: NSTextField] = [:]
    /// The four scores. Shown only when "Show Reasons in Pop-Ups" is on.
    private let chips = NSStackView()
    private let list = NSStackView()
    private let acceptAllButton = NSButton(title: "Accept all", target: nil, action: nil)
    private let moreButton = NSButton(title: "", target: nil, action: nil)
    private let panelWidth: CGFloat = 320
    private let inset: CGFloat = 14

    var isVisible: Bool { panel?.isVisible ?? false }
    var frame: NSRect { panel?.frame ?? .zero }

    /// - Parameter field: The text field being checked. Where there is
    ///   room the panel opens beside it rather than over the writing.
    func show(anchoredTo anchor: NSRect, beside field: NSRect? = nil) {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        self.anchor = anchor
        self.field = field
        fit()
        panel.setFrameOrigin(origin(for: panel.frame.size))
        panel.orderFrontRegardless()
    }

    /// Hides the panel and lets go of the words it was showing. It is
    /// filled afresh each time it opens.
    func hide() {
        panel?.orderOut(nil)
        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
    }

    func update(
        score: WritingScore,
        tone: DetectedTone,
        suggestions: [WritingSuggestion],
        text: String,
        wordCount: Int,
        featured: WritingSuggestion? = nil,
        featuredNote: String = "",
        featuredPosition: (current: Int, total: Int) = (1, 1),
        rewriteState: RewriteState = .unavailable
    ) {
        if panel == nil {
            panel = makePanel()
        }
        self.rewriteState = rewriteState
        moreButton.isEnabled = rewriteState != .busy
        moreButton.toolTip = rewriteState == .busy
            ? "Working on it…"
            : "Rewrite or translate the whole message"

        scoreOrb.score = score.overall
        toneLabel.stringValue = "\(tone.emoji)  \(tone.label)"
        toneLabel.toolTip = tone.advice
        // The list is kept to the suggestions. The word count, the four
        // scores and the reason beside each suggestion are there when asked for.
        let notes = PoshSettings.shared.popUpNotes
        let noun = suggestions.count == 1 ? "suggestion" : "suggestions"
        let headline = suggestions.isEmpty ? "Looking rather polished" : "\(suggestions.count) \(noun)"
        summaryLabel.stringValue = notes ? "\(headline) · \(wordCount) words" : headline
        chips.isHidden = !notes
        for category in WritingSuggestion.Category.allCases {
            chipLabels[category]?.stringValue = "\(shortName(category)) \(score.value(for: category))"
        }

        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let rowWidth = panelWidth - inset * 2
        let source = text as NSString
        if let featured {
            let row = SuggestionRowView(
                suggestion: featured,
                original: "",
                style: .list,
                width: rowWidth,
                showsMore: false,
                showsPager: true,
                tint: PoshTheme.poshness,
                note: featuredPosition.total > 1 && notes
                    ? "\(featuredPosition.current) of \(featuredPosition.total) · \(featuredNote)"
                    : featuredNote
            )
            row.setPager(current: featuredPosition.current, total: featuredPosition.total)
            row.onAccept = { [weak self] _ in
                self?.onAccept?(featured)
            }
            row.onDismiss = { [weak self] in
                self?.onDismiss?(featured)
            }
            row.onNext = { [weak self] in
                self?.onNextFeatured?()
            }
            list.addArrangedSubview(row)
        }
        if suggestions.isEmpty, featured == nil {
            let empty = NSTextField(labelWithString: "Nothing to correct. Carry on.")
            empty.font = .systemFont(ofSize: 12)
            empty.textColor = .secondaryLabelColor
            list.addArrangedSubview(empty)
        }
        for suggestion in suggestions {
            let original = NSMaxRange(suggestion.range) <= source.length
                ? source.substring(with: suggestion.range)
                : ""
            let row = SuggestionRowView(
                suggestion: suggestion,
                original: original,
                style: .list,
                width: rowWidth,
                showsMore: false
            )
            row.onAccept = { [weak self] replacement in
                let chosen = replacement == suggestion.replacement
                    ? suggestion
                    : WritingSuggestion(
                        range: suggestion.range,
                        title: suggestion.title,
                        explanation: suggestion.explanation,
                        replacement: replacement,
                        kind: suggestion.kind
                    )
                self?.onAccept?(chosen)
            }
            row.onDismiss = { [weak self] in
                self?.onDismiss?(suggestion)
            }
            list.addArrangedSubview(row)
        }
        acceptAllButton.isHidden = !suggestions.contains { !$0.isAdvisory }
        fit()
    }

    // MARK: - Layout

    private func shortName(_ category: WritingSuggestion.Category) -> String {
        switch category {
        case .correctness: "Correct"
        case .clarity: "Clear"
        case .poshness: "Posh"
        case .courtesy: "Polite"
        }
    }

    /// Grows and shrinks the panel with its list, up to a comfortable height.
    private func fit() {
        guard let panel, let root else { return }
        list.layoutSubtreeIfNeeded()
        scrollHeight?.constant = min(292, max(26, list.fittingSize.height))
        root.layoutSubtreeIfNeeded()
        let size = NSSize(width: panelWidth, height: root.fittingSize.height)
        guard abs(panel.frame.height - size.height) > 0.5 else { return }
        panel.setContentSize(size)
        if panel.isVisible {
            panel.setFrameOrigin(origin(for: size))
        }
    }

    /// Beside the field when there is room; otherwise above the bar, or below it.
    private func origin(for size: NSSize) -> NSPoint {
        let visible = NSScreen.screens.first(where: { $0.frame.intersects(anchor) })?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var x = anchor.maxX - size.width
        var y = anchor.maxY + 8
        if y + size.height > visible.maxY - 8 {
            y = anchor.minY - size.height - 8
        }
        if let field {
            // Beside the field, level with the bar, so the writing stays in view.
            if field.maxX + 12 + size.width <= visible.maxX - 8 {
                x = field.maxX + 12
                y = anchor.minY
            } else if field.minX - 12 - size.width >= visible.minX + 8 {
                x = field.minX - 12 - size.width
                y = anchor.minY
            }
        }
        x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
        y = min(max(y, visible.minY + 8), visible.maxY - size.height - 8)
        return NSPoint(x: x, y: y)
    }

    private func makePanel() -> NSPanel {
        let glass = GlassView(material: .popover, scrim: true)
        glass.frame = NSRect(x: 0, y: 0, width: panelWidth, height: 220)
        glass.cornerRadius = 18
        glass.outline()

        scoreOrb.translatesAutoresizingMaskIntoConstraints = false
        scoreOrb.widthAnchor.constraint(equalToConstant: 46).isActive = true
        scoreOrb.heightAnchor.constraint(equalToConstant: 46).isActive = true

        toneLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        summaryLabel.font = .systemFont(ofSize: 11)
        summaryLabel.textColor = .secondaryLabelColor
        let headings = NSStackView(views: [toneLabel, summaryLabel])
        headings.orientation = .vertical
        headings.alignment = .leading
        headings.spacing = 2

        let close = iconButton("xmark", label: "Close", action: #selector(closePressed))
        let header = NSStackView(views: [scoreOrb, headings, SpacerView(), close])
        header.orientation = .horizontal
        header.distribution = .fill
        header.alignment = .centerY
        header.spacing = 10

        chips.orientation = .horizontal
        chips.alignment = .centerY
        chips.spacing = 5
        for category in WritingSuggestion.Category.allCases {
            let label = NSTextField(labelWithString: "\(shortName(category)) 100")
            label.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
            label.textColor = .secondaryLabelColor
            label.toolTip = "\(category.displayName) score out of 100"
            chipLabels[category] = label
            chips.addArrangedSubview(DotView(tint: PoshTheme.color(for: category), diameter: 7))
            chips.addArrangedSubview(label)
            chips.setCustomSpacing(11, after: label)
        }

        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 6
        list.translatesAutoresizingMaskIntoConstraints = false

        let scroll = NSScrollView()
        scroll.contentView = FlippedClipView()
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = list
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let height = scroll.heightAnchor.constraint(equalToConstant: 60)
        height.isActive = true
        scrollHeight = height
        NSLayoutConstraint.activate([
            list.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            list.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor)
        ])

        acceptAllButton.target = self
        acceptAllButton.action = #selector(acceptAllPressed)
        acceptAllButton.bezelStyle = .rounded
        acceptAllButton.controlSize = .small
        acceptAllButton.bezelColor = PoshTheme.seaGlassDeep

        moreButton.target = self
        moreButton.action = #selector(morePressed(_:))
        moreButton.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Rewrite or translate")
        moreButton.imagePosition = .imageOnly
        moreButton.isBordered = false
        moreButton.contentTintColor = .secondaryLabelColor
        moreButton.toolTip = "Rewrite or translate the whole message"
        let pause = iconButton("pause.circle", label: "Pause for an hour", action: #selector(pausePressed))
        let footer = NSStackView(views: [acceptAllButton, SpacerView(), moreButton, pause])
        footer.orientation = .horizontal
        footer.distribution = .fill
        footer.alignment = .centerY
        footer.spacing = 12

        let root = NSStackView(views: [header, chips, scroll, footer])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 10
        root.edgeInsets = NSEdgeInsets(top: inset, left: inset, bottom: 12, right: inset)
        root.translatesAutoresizingMaskIntoConstraints = false
        glass.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
            root.topAnchor.constraint(equalTo: glass.topAnchor),
            root.bottomAnchor.constraint(equalTo: glass.bottomAnchor),
            root.widthAnchor.constraint(equalToConstant: panelWidth)
        ])
        for view in [header, scroll, footer] {
            view.widthAnchor.constraint(equalToConstant: panelWidth - inset * 2).isActive = true
        }
        self.root = root

        let panel = InteractiveSuggestionPanel(
            contentRect: glass.frame,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.contentView = glass
        panel.setContentSize(glass.frame.size)
        return panel
    }

    private func iconButton(_ symbol: String, label: String, action: Selector) -> NSButton {
        let button = NSButton(
            image: NSImage(systemSymbolName: symbol, accessibilityDescription: label) ?? NSImage(),
            target: self,
            action: action
        )
        button.isBordered = false
        button.contentTintColor = .secondaryLabelColor
        button.toolTip = label
        return button
    }

    // MARK: - Actions

    @objc private func acceptAllPressed() {
        onAcceptAll?()
    }

    @objc private func pausePressed() {
        onPause?()
    }

    @objc private func closePressed() {
        hide()
    }

    @objc private func morePressed(_ sender: NSButton) {
        let menu = NSMenu()
        func add(_ title: String, _ tag: Int, to target: NSMenu) {
            let item = NSMenuItem(title: title, action: #selector(menuAction(_:)), keyEquivalent: "")
            item.tag = tag
            item.target = self
            target.addItem(item)
        }
        if rewriteState != .unavailable {
            add("Polish Whole Message", 1, to: menu)
            add("Rephrase", 2, to: menu)
        }
        add("Shorten", 3, to: menu)
        add("Friendlier", 4, to: menu)
        add("More Formal", 5, to: menu)
        menu.addItem(.separator())
        let translate = NSMenuItem(title: "Translate", action: nil, keyEquivalent: "")
        let languages = NSMenu()
        for (index, language) in PoshTranslator.languages.enumerated() {
            add(language.name, 100 + index, to: languages)
        }
        translate.submenu = languages
        menu.addItem(translate)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func menuAction(_ sender: NSMenuItem) {
        switch sender.tag {
        case 1: onRewrite?(.polish)
        case 2: onRewrite?(.rephrase)
        case 3: onRewrite?(.shorten)
        case 4: onRewrite?(.friendlier)
        case 5: onRewrite?(.moreFormal)
        case 100..<(100 + PoshTranslator.languages.count):
            let language = PoshTranslator.languages[sender.tag - 100]
            onTranslate?(language.name, language.identifier)
        default:
            break
        }
    }
}
