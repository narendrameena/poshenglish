import AppKit
import PoshEnglishCore
import Translation

/// Helpers for finding spans of text.
enum TextRanges {
    /// The sentence that contains `range`, without leading spaces.
    static func sentence(around range: NSRange, in text: String) -> NSRange {
        let source = text as NSString
        guard NSMaxRange(range) <= source.length else { return NSRange(location: 0, length: 0) }
        var start = range.location
        var end = NSMaxRange(range)
        while start > 0 {
            let unit = source.character(at: start - 1)
            if unit == 46 || unit == 33 || unit == 63 || unit == 10 || unit == 13 { break }
            start -= 1
        }
        // A range that already runs to the end of its sentence stays as it is.
        var closed = false
        if range.length > 0 {
            let last = source.character(at: end - 1)
            closed = last == 46 || last == 33 || last == 63
        }
        while !closed, end < source.length {
            let unit = source.character(at: end)
            if unit == 10 || unit == 13 { break }
            end += 1
            if unit == 46 || unit == 33 || unit == 63 { break }
        }
        while start < end, source.character(at: start) == 32 {
            start += 1
        }
        return NSRange(location: start, length: end - start)
    }
}

/// A replacement you click to accept. On a card it is a tinted chip, so it
/// plainly reads as the thing to click; it deepens under the pointer.
@MainActor
final class ChoiceView: NSView {
    enum Look {
        /// Plain words that light up under the pointer, for list rows.
        case plain
        /// A filled chip: the main replacement on a card.
        case chip
        /// An outlined chip: another choice on a card.
        case outline
    }

    var onClick: (() -> Void)?

    private let label: NSTextField
    private let isEnabled: Bool
    private let look: Look
    private var trackingArea: NSTrackingArea?
    private var isHovered = false {
        didSet {
            if oldValue != isHovered {
                needsDisplay = true
            }
        }
    }

    var text: String {
        get { label.stringValue }
        set {
            label.stringValue = newValue
            setAccessibilityLabel(isEnabled ? "Accept: \(newValue)" : newValue)
            invalidateIntrinsicContentSize()
        }
    }

    /// - Parameter emphasis: For a rewritten phrase or sentence, the words
    ///   that are new. They are set in bold on a soft tint and the rest is
    ///   set plainly, so the change can be seen at a glance.
    init(
        text: String,
        primary: Bool,
        enabled: Bool,
        maxWidth: CGFloat,
        emphasis: [NSRange]? = nil,
        look: Look = .plain
    ) {
        label = NSTextField(wrappingLabelWithString: text)
        isEnabled = enabled
        self.look = enabled ? look : .plain
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let side: CGFloat = self.look == .plain ? 6 : 9
        let top: CGFloat = self.look == .plain ? 3 : 5
        label.font = .systemFont(ofSize: primary ? 14 : 12.5, weight: primary ? .semibold : .medium)
        label.textColor = primary || self.look != .plain ? .labelColor : .secondaryLabelColor
        if let emphasis {
            let size: CGFloat = primary ? 13.5 : 12.5
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byWordWrapping
            paragraph.lineSpacing = 2
            let styled = NSMutableAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: size),
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: paragraph
            ])
            for range in emphasis where NSMaxRange(range) <= styled.length {
                styled.addAttributes([
                    .font: NSFont.systemFont(ofSize: size, weight: .bold)
                ], range: range)
            }
            label.attributedStringValue = styled
        }
        label.preferredMaxLayoutWidth = maxWidth - side * 2
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: side),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -side),
            label.topAnchor.constraint(equalTo: topAnchor, constant: top),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -top),
            widthAnchor.constraint(lessThanOrEqualToConstant: maxWidth)
        ])

        setAccessibilityElement(true)
        setAccessibilityRole(enabled ? .button : .staticText)
        setAccessibilityLabel(enabled ? "Accept: \(text)" : text)
        if enabled {
            toolTip = "Click to accept"
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isEnabled, let superview else { return nil }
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
        isHovered = isEnabled
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        // Handled on mouse-up, so a press that drifts off the word does nothing.
    }

    override func mouseUp(with event: NSEvent) {
        guard isEnabled, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onClick?()
    }

    override func resetCursorRects() {
        if isEnabled {
            addCursorRect(bounds, cursor: .pointingHand)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        onClick?()
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        switch look {
        case .chip:
            PoshTheme.seaGlass.withAlphaComponent(isHovered ? 0.42 : 0.22).setFill()
            shape.fill()
        case .outline:
            if isHovered {
                PoshTheme.seaGlass.withAlphaComponent(0.24).setFill()
                shape.fill()
            }
            NSColor.separatorColor.setStroke()
            shape.lineWidth = 1
            shape.stroke()
        case .plain:
            guard isHovered else { return }
            PoshTheme.seaGlass.withAlphaComponent(0.26).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
        }
    }
}

/// One suggestion.
///
/// As a **card** under a word it is kept to the suggestion and its buttons:
/// the words being replaced (struck through), the replacement as a chip to
/// click, then Dismiss, more options and a way to the full list.
///
/// As a **list row** it is the replacement, the words it replaces and a bin.
///
/// Why the change is suggested is the replacement's tooltip. It is written
/// out underneath only when "Show Reasons in Pop-Ups" is on.
@MainActor
final class SuggestionRowView: NSView {
    enum Style {
        case card
        case list
    }

    var onAccept: ((String) -> Void)?
    var onDismiss: (() -> Void)?
    var onMore: ((NSButton) -> Void)?
    var onNext: (() -> Void)?
    /// Opens the full list of suggestions. Cards only.
    var onSeeAll: (() -> Void)?

    private var nextButton: NSButton?
    private let choices = NSStackView()
    private let detail: NSTextField
    private let struck = NSTextField(labelWithString: "")
    private let widestChoice: CGFloat
    private let isCard: Bool
    private let acceptsClicks: Bool
    private var primaryChoice: ChoiceView?
    private var shownAlternatives: [String] = []
    private var originalText: String
    /// What the suggestion is and why: the replacement's tooltip.
    private var reason = ""
    /// Whether the reason is written out as well. Advice with nothing to
    /// click always has it, since the reason is all there is to it.
    private let showsReason: Bool
    /// Whether a card shows the words being replaced, struck through, above
    /// the replacement. A whole sentence opened from its P sign leaves them
    /// out: the sentence is right there above the card.
    private let showsOriginal: Bool

    /// Room for the replacement: in a list row, narrower while the Next button is showing.
    private var choiceWidth: CGFloat {
        if isCard {
            return widestChoice
        }
        return widestChoice - ((nextButton?.isHidden ?? true) ? 0 : 24)
    }

    init(
        suggestion: WritingSuggestion,
        original: String,
        alternatives: [String] = [],
        style: Style,
        width: CGFloat,
        showsMore: Bool,
        showsPager: Bool = false,
        tint customTint: NSColor? = nil,
        note customNote: String? = nil,
        showsSeeAll: Bool = false,
        explains: Bool? = nil,
        showsOriginal: Bool = true
    ) {
        isCard = style == .card
        acceptsClicks = !suggestion.isAdvisory
        self.showsOriginal = showsOriginal
        // In a pop-up the reason is written out only when asked for. The
        // list in the window says whether it wants it.
        showsReason = suggestion.isAdvisory || (explains ?? PoshSettings.shared.popUpNotes)
        originalText = suggestion.isAdvisory ? "" : original
        let inset: CGFloat = style == .card ? 14 : 12
        if style == .card {
            widestChoice = width - inset * 2
            detail = NSTextField(wrappingLabelWithString: "")
        } else {
            widestChoice = width - inset * 2 - 16 - (24 + (showsMore ? 24 : 0)) - 8
            detail = NSTextField(labelWithString: "")
        }
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let tint = customTint ?? PoshTheme.color(for: suggestion.category)
        choices.orientation = .vertical
        choices.alignment = .leading
        choices.spacing = isCard ? 5 : 0
        let primaryText = suggestion.isAdvisory
            ? suggestion.title
            : SuggestionRowView.display(suggestion.replacement)
        rebuildChoices(primary: primaryText, alternatives: alternatives)

        detail.font = .systemFont(ofSize: isCard ? 11.5 : 11)
        detail.textColor = .secondaryLabelColor

        let root = isCard
            ? makeCard(content: width - inset * 2, showsMore: showsMore, showsSeeAll: showsSeeAll)
            : makeListRow(tint: tint, content: width - inset * 2, showsMore: showsMore, showsPager: showsPager)
        root.edgeInsets = isCard
            ? NSEdgeInsets(top: 11, left: inset, bottom: 9, right: inset)
            : NSEdgeInsets(top: 8, left: inset, bottom: 9, right: inset)
        root.translatesAutoresizingMaskIntoConstraints = false
        addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: leadingAnchor),
            root.trailingAnchor.constraint(equalTo: trailingAnchor),
            root.topAnchor.constraint(equalTo: topAnchor),
            root.bottomAnchor.constraint(equalTo: bottomAnchor),
            widthAnchor.constraint(equalToConstant: width)
        ])
        // Only the suggestion and its buttons, unless reasons are asked for.
        let why = customNote ?? suggestion.explanation
        var title = suggestion.title
        if title.hasPrefix("Spelling") {
            title = "Spelling"
        }
        reason = why.isEmpty ? title : (isCard ? "\(title): \(why)" : why)
        setDetail(original: originalText, note: showsReason ? why : "")
        applyReason()

        if !isCard {
            wantsLayer = true
            layer?.cornerRadius = 11
            layer?.cornerCurve = .continuous
            layer?.borderWidth = 1
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // List rows take their colours afresh whenever light or dark mode changes.
    override var wantsUpdateLayer: Bool { !isCard }

    override func updateLayer() {
        layer?.backgroundColor = PoshTheme.rowFill.cgColor
        layer?.borderColor = PoshTheme.rowBorder.cgColor
    }

    // MARK: - Layout

    private func makeCard(content: CGFloat, showsMore: Bool, showsSeeAll: Bool) -> NSStackView {
        struck.lineBreakMode = .byTruncatingTail
        struck.maximumNumberOfLines = 1
        struck.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        detail.preferredMaxLayoutWidth = content
        detail.maximumNumberOfLines = 4

        let line = NSBox()
        line.boxType = .separator

        // Dismiss, more options and the way to the full list. There is no
        // Accept button: the wording itself is what you click.
        var actions: [NSView] = []
        actions.append(SuggestionRowView.textButton(
            "Dismiss",
            symbol: "trash",
            target: self,
            action: #selector(dismissPressed)
        ))
        if showsMore {
            actions.append(SuggestionRowView.iconButton(
                "ellipsis",
                label: "More: rephrase, shorten, translate",
                target: self,
                action: #selector(morePressed(_:))
            ))
        }
        // Appears once there is more than one wording to step through.
        let next = SuggestionRowView.iconButton(
            "arrow.right.circle",
            label: "Next alternative",
            target: self,
            action: #selector(nextPressed)
        )
        next.isHidden = true
        nextButton = next
        actions.append(next)
        actions.append(SpacerView())
        if showsSeeAll {
            actions.append(SuggestionRowView.textButton(
                "All suggestions",
                symbol: "chevron.right",
                trailing: true,
                target: self,
                action: #selector(seeAllPressed)
            ))
        }
        let footer = NSStackView(views: actions)
        footer.orientation = .horizontal
        footer.distribution = .fill
        footer.alignment = .centerY
        footer.spacing = 12

        let root = NSStackView(views: [struck, choices, detail, line, footer])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 6
        root.setCustomSpacing(9, after: choices)
        root.setCustomSpacing(9, after: detail)
        root.setCustomSpacing(6, after: line)
        for view in [line, footer] as [NSView] {
            view.widthAnchor.constraint(equalToConstant: content).isActive = true
        }
        struck.widthAnchor.constraint(lessThanOrEqualToConstant: content).isActive = true
        detail.widthAnchor.constraint(lessThanOrEqualToConstant: content).isActive = true
        return root
    }

    private func makeListRow(tint: NSColor, content: CGFloat, showsMore: Bool, showsPager: Bool) -> NSStackView {
        let dot = DotView(tint: tint, diameter: 8)
        let dotHolder = NSView()
        dotHolder.translatesAutoresizingMaskIntoConstraints = false
        dotHolder.addSubview(dot)
        NSLayoutConstraint.activate([
            dotHolder.widthAnchor.constraint(equalToConstant: 8),
            dotHolder.heightAnchor.constraint(equalToConstant: 23),
            dot.centerXAnchor.constraint(equalTo: dotHolder.centerXAnchor),
            dot.centerYAnchor.constraint(equalTo: dotHolder.centerYAnchor)
        ])

        var topViews: [NSView] = [dotHolder, choices, SpacerView()]
        if showsMore || showsPager {
            let next = SuggestionRowView.iconButton(
                "arrow.right.circle",
                label: "Next alternative",
                target: self,
                action: #selector(nextPressed)
            )
            next.isHidden = true
            nextButton = next
            topViews.append(next)
        }
        topViews.append(SuggestionRowView.iconButton(
            "trash",
            label: "Dismiss",
            target: self,
            action: #selector(dismissPressed)
        ))
        if showsMore {
            topViews.append(SuggestionRowView.iconButton(
                "ellipsis",
                label: "More options",
                target: self,
                action: #selector(morePressed(_:))
            ))
        }
        let top = NSStackView(views: topViews)
        top.orientation = .horizontal
        top.distribution = .fill
        top.alignment = .top
        top.spacing = 8

        detail.lineBreakMode = .byTruncatingTail
        detail.maximumNumberOfLines = 1
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let root = NSStackView(views: [top, detail])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 2
        top.widthAnchor.constraint(equalToConstant: content).isActive = true
        detail.widthAnchor.constraint(lessThanOrEqualToConstant: content).isActive = true
        return root
    }

    // MARK: - Changing what is shown

    /// The replacement currently on offer.
    var primaryText: String {
        primaryChoice?.text ?? ""
    }

    /// Whether a line of explanation is on show under the replacement.
    var showsNote: Bool {
        !detail.isHidden && !detail.stringValue.isEmpty
    }

    /// The second line of a list row, as it reads.
    var detailText: String {
        detail.isHidden ? "" : detail.stringValue
    }

    /// Shows a different replacement, for example after "Shorten".
    func setPrimary(_ text: String, original: String, note: String) {
        originalText = original
        rebuildChoices(primary: SuggestionRowView.display(text), alternatives: [])
        reason = note
        setDetail(original: original, note: showsReason ? note : "")
        applyReason()
    }

    /// The reason for the suggestion is the replacement's tooltip.
    private func applyReason() {
        guard acceptsClicks, let primaryChoice else { return }
        var why = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = why.last, ".…".contains(last) {
            why.removeLast()
        }
        primaryChoice.toolTip = why.isEmpty ? "Click to accept" : "\(why). Click to accept."
    }

    func setNote(_ note: String) {
        setDetail(original: "", note: note)
    }

    /// Shows the Next button when there are several wordings to step through.
    func setPager(current: Int, total: Int) {
        let wasHidden = nextButton?.isHidden ?? true
        nextButton?.isHidden = total < 2
        nextButton?.toolTip = "Next alternative (\(current) of \(total))"
        if !isCard, wasHidden != (nextButton?.isHidden ?? true), let primaryChoice {
            rebuildChoices(primary: primaryChoice.text, alternatives: shownAlternatives)
        }
    }

    /// Accepts the main replacement, as a click on it would.
    func performAccept() {
        guard acceptsClicks, let primaryChoice else { return }
        onAccept?(SuggestionRowView.undisplay(primaryChoice.text))
    }

    /// Adds a second thing to click under the main replacement, such as the
    /// whole sentence polished in one go.
    func addExtraChoice(caption: String, text: String, original: String? = nil, action: @escaping () -> Void) {
        if !isCard || showsReason {
            let label = NSTextField(labelWithString: caption.uppercased())
            label.font = .systemFont(ofSize: 9, weight: .semibold)
            label.textColor = .tertiaryLabelColor
            let holder = NSStackView(views: [label])
            holder.edgeInsets = NSEdgeInsets(top: 4, left: isCard ? 2 : 6, bottom: 0, right: 0)
            choices.addArrangedSubview(holder)
        }
        let choice = ChoiceView(
            text: text,
            primary: false,
            enabled: true,
            maxWidth: choiceWidth,
            emphasis: original.map { SuggestionRowView.emphasis(in: text, comparedWith: $0) } ?? nil,
            look: isCard ? .outline : .plain
        )
        choice.onClick = action
        choice.toolTip = "\(caption): click to use it"
        choices.addArrangedSubview(choice)
    }

    private func rebuildChoices(primary: String, alternatives: [String]) {
        shownAlternatives = alternatives
        choices.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let main = ChoiceView(
            text: primary,
            primary: true,
            enabled: acceptsClicks,
            maxWidth: choiceWidth,
            emphasis: SuggestionRowView.emphasis(in: primary, comparedWith: originalText),
            look: isCard ? .chip : .plain
        )
        main.onClick = { [weak self] in
            self?.onAccept?(SuggestionRowView.undisplay(primary))
        }
        choices.addArrangedSubview(main)
        primaryChoice = main
        for alternative in alternatives.prefix(3) where alternative != primary {
            let choice = ChoiceView(
                text: alternative,
                primary: false,
                enabled: acceptsClicks,
                maxWidth: choiceWidth,
                look: isCard ? .outline : .plain
            )
            choice.onClick = { [weak self] in
                self?.onAccept?(alternative)
            }
            choices.addArrangedSubview(choice)
        }
        applyReason()
    }

    private func setDetail(original: String, note: String) {
        let trimmed = original
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
        if isCard {
            // The words being replaced sit above the chip, struck through.
            let shown = trimmed.count > 90 ? String(trimmed.prefix(87)) + "…" : trimmed
            struck.attributedStringValue = NSAttributedString(string: shown, attributes: [
                .font: NSFont.systemFont(ofSize: 12),
                .foregroundColor: NSColor.secondaryLabelColor,
                .strikethroughStyle: NSUnderlineStyle.single.rawValue
            ])
            struck.isHidden = trimmed.isEmpty || !showsOriginal
            detail.stringValue = note
            detail.isHidden = note.isEmpty
            return
        }
        let text = NSMutableAttributedString()
        let font = NSFont.systemFont(ofSize: 11)
        if !trimmed.isEmpty {
            let shown = trimmed.count > 44 ? String(trimmed.prefix(41)) + "…" : trimmed
            text.append(NSAttributedString(
                string: shown,
                attributes: [
                    .font: font,
                    .foregroundColor: NSColor.secondaryLabelColor,
                    .strikethroughStyle: NSUnderlineStyle.single.rawValue
                ]
            ))
        }
        if !note.isEmpty {
            if text.length > 0 {
                text.append(NSAttributedString(string: "   ", attributes: [.font: font]))
            }
            text.append(NSAttributedString(
                string: note,
                attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor]
            ))
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        text.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: text.length))
        detail.attributedStringValue = text
        detail.toolTip = note.isEmpty ? nil : note
        detail.isHidden = text.length == 0
    }

    // MARK: - Buttons

    @objc private func dismissPressed() {
        onDismiss?()
    }

    @objc private func morePressed(_ sender: NSButton) {
        onMore?(sender)
    }

    @objc private func nextPressed() {
        onNext?()
    }

    @objc private func seeAllPressed() {
        onSeeAll?()
    }

    // MARK: - Helpers

    /// For a rewrite of several words, the words that changed. Nil for a
    /// short replacement, which is shown whole in bold.
    private static func emphasis(in replacement: String, comparedWith original: String) -> [NSRange]? {
        guard replacement.split(separator: " ").count >= 4,
              original.split(separator: " ").count >= 3,
              replacement.count <= 1_200 else { return nil }
        return SentenceDiff.changedRanges(from: original, to: replacement)
    }

    private static func display(_ replacement: String) -> String {
        replacement == " " ? "(one space)" : replacement
    }

    private static func undisplay(_ shown: String) -> String {
        shown == "(one space)" ? " " : shown
    }

    private static func iconButton(_ symbol: String, label: String, target: AnyObject, action: Selector) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label) ?? NSImage()
        let button = NSButton(image: image, target: target, action: action)
        button.isBordered = false
        button.contentTintColor = .secondaryLabelColor
        button.toolTip = label
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: 16).isActive = true
        button.heightAnchor.constraint(equalToConstant: 23).isActive = true
        return button
    }

    /// A quiet button with a word and a small symbol, for the foot of a card.
    private static func textButton(
        _ title: String,
        symbol: String,
        trailing: Bool = false,
        target: AnyObject,
        action: Selector
    ) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10.5, weight: .regular))
        let button = NSButton(title: title, image: image ?? NSImage(), target: target, action: action)
        button.isBordered = false
        button.imagePosition = trailing ? .imageTrailing : .imageLeading
        button.imageHugsTitle = true
        button.font = .systemFont(ofSize: 11.5)
        button.contentTintColor = .secondaryLabelColor
        return button
    }
}

/// The small card that appears under an underlined word.
/// Click the replacement to accept it; the bin dismisses it; the dots hold
/// rephrasing, shortening, tone changes and translation, each with a Next
/// arrow when there is more than one wording to choose from.
@MainActor
final class SuggestionCardPanel: NSObject {
    var onAccept: ((WritingSuggestion) -> Void)?
    var onDismiss: ((WritingSuggestion) -> Void)?
    var onAddToDictionary: ((WritingSuggestion) -> Void)?
    /// "Stop showing suggestions like this": switches a whole group off.
    var onMuteCategory: ((WritingSuggestion.Category) -> Void)?
    /// The sentence around a suggestion, for whole-sentence rewrites.
    var sentenceProvider: ((WritingSuggestion) -> (text: String, range: NSRange)?)?
    /// Opens the full list of suggestions. When set, cards offer "All suggestions".
    var onSeeAll: (() -> Void)?

    private struct Offer {
        let replacement: String
        let range: NSRange
        let original: String
        let note: String
    }

    private let width: CGFloat = 360
    private let analyser = LocalWritingAnalyser()
    private var panel: NSPanel?
    private var row: SuggestionRowView?
    private var analysed: WritingSuggestion?
    private var current: WritingSuggestion?
    private var original = ""
    private var anchor = CGRect.zero
    private var aiAvailable = false
    private var offers: [Offer] = []
    private var offerIndex = 0
    /// Changes whenever the card is asked for something new, so late answers are dropped.
    private var request = 0

    var isVisible: Bool { panel?.isVisible ?? false }
    var frame: NSRect { panel?.frame ?? .zero }

    /// Up to two other spellings for a misspelt word, fetched only when its card opens.
    static func spellingAlternatives(for suggestion: WritingSuggestion, in text: String) -> [String] {
        guard suggestion.kind == .spelling,
              NSMaxRange(suggestion.range) <= (text as NSString).length else {
            return []
        }
        let guesses = NSSpellChecker.shared.guesses(
            forWordRange: suggestion.range,
            in: text,
            language: "en_GB",
            inSpellDocumentWithTag: 0
        ) ?? []
        return Array(guesses.filter { $0 != suggestion.replacement }.prefix(2))
    }

    func show(
        _ suggestion: WritingSuggestion,
        original: String,
        alternatives: [String] = [],
        sentence: WritingSuggestion? = nil,
        anchor: CGRect,
        aiAvailable: Bool,
        showsOriginal: Bool = true
    ) {
        analysed = suggestion
        current = suggestion
        self.original = original
        self.anchor = anchor
        self.aiAvailable = aiAvailable
        offers = []
        offerIndex = 0
        request += 1

        let row = SuggestionRowView(
            suggestion: suggestion,
            original: original,
            alternatives: alternatives,
            style: .card,
            width: width,
            showsMore: !suggestion.isAdvisory,
            showsSeeAll: onSeeAll != nil,
            showsOriginal: showsOriginal
        )
        row.onSeeAll = { [weak self] in
            self?.hide()
            self?.onSeeAll?()
        }
        row.onAccept = { [weak self] replacement in
            self?.accept(replacement)
        }
        row.onDismiss = { [weak self] in
            guard let self, let analysed = self.analysed else { return }
            self.hide()
            self.onDismiss?(analysed)
        }
        row.onMore = { [weak self] button in
            self?.showMenu(from: button)
        }
        row.onNext = { [weak self] in
            self?.showNextOffer()
        }
        if let sentence, sentence.id != suggestion.id {
            // One click to polish the whole sentence instead of this one phrase.
            row.addExtraChoice(
                caption: "Whole sentence",
                text: sentence.replacement,
                original: sentenceProvider?(sentence)?.text
            ) { [weak self] in
                self?.hide()
                self?.onAccept?(sentence)
            }
        }
        self.row = row

        let glass = GlassView(material: .popover, scrim: true)
        glass.cornerRadius = 14
        glass.outline()
        glass.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
            row.topAnchor.constraint(equalTo: glass.topAnchor),
            row.bottomAnchor.constraint(equalTo: glass.bottomAnchor)
        ])
        let size = NSSize(width: width, height: max(60, row.fittingSize.height))
        glass.frame = NSRect(origin: .zero, size: size)

        let panel = self.panel ?? makePanel()
        self.panel = panel
        let wasVisible = panel.isVisible
        panel.contentView = glass
        panel.setContentSize(size)
        panel.setFrameOrigin(origin(for: size))
        if wasVisible || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        } else {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                panel.animator().alphaValue = 1
            }
        }
    }

    func hide() {
        request += 1
        panel?.orderOut(nil)
        // Nothing of the words is kept once the card has gone. The views are
        // let go a moment later, since one of them may be handling the click
        // that closed the card.
        if row != nil {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.row == nil else { return }
                self.panel?.contentView = NSView()
            }
        }
        row = nil
        analysed = nil
        current = nil
        original = ""
        offers = []
    }

    /// Accepts the replacement on show, as a click on it would.
    func performAccept() {
        row?.performAccept()
    }

    /// Starts offering other wordings, as the menu would. Used by the preview.
    func demonstrate(_ style: RewriteStyle) {
        startOffers(style)
    }

    // MARK: - Private

    private func makePanel() -> NSPanel {
        let panel = InteractiveSuggestionPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 60),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        return panel
    }

    /// Just below the underlined words, or above them when there is no room.
    private func origin(for size: NSSize) -> NSPoint {
        let visible = NSScreen.screens.first(where: { $0.frame.intersects(anchor) })?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var x = anchor.minX - 8
        var y = anchor.minY - size.height - 8
        if y < visible.minY + 8 {
            y = anchor.maxY + 8
        }
        x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
        y = min(max(y, visible.minY + 8), visible.maxY - size.height - 8)
        return NSPoint(x: x, y: y)
    }

    private func resize() {
        guard let panel, let row else { return }
        let size = NSSize(width: width, height: max(60, row.fittingSize.height))
        panel.setContentSize(size)
        panel.setFrameOrigin(origin(for: size))
    }

    private func accept(_ replacement: String) {
        guard let current else { return }
        let chosen = WritingSuggestion(
            range: current.range,
            title: current.title,
            explanation: current.explanation,
            replacement: replacement,
            kind: current.kind
        )
        hide()
        onAccept?(chosen)
    }

    private func note(_ text: String) {
        row?.setNote(text)
        row?.setPager(current: 1, total: 1)
        resize()
    }

    private func showOffer(at index: Int) {
        guard let analysed, offers.indices.contains(index) else { return }
        offerIndex = index
        let offer = offers[index]
        current = WritingSuggestion(
            range: offer.range,
            title: offer.note,
            explanation: offer.note,
            replacement: offer.replacement,
            kind: offer.range == analysed.range ? analysed.kind : .sentence
        )
        row?.setPager(current: index + 1, total: offers.count)
        row?.setPrimary(offer.replacement, original: offer.original, note: offer.note)
        resize()
    }

    private func showNextOffer() {
        guard offers.count > 1 else { return }
        showOffer(at: (offerIndex + 1) % offers.count)
    }

    private func add(_ offer: Offer) {
        guard !offers.contains(where: { $0.replacement == offer.replacement && $0.range == offer.range }) else {
            return
        }
        offers.append(offer)
    }

    /// Offers other wordings: the instant rule-based ones first, then whole-sentence
    /// alternatives from Apple Intelligence when this Mac has it.
    private func startOffers(_ style: RewriteStyle) {
        guard let analysed else { return }
        request += 1
        let ticket = request
        offers = []
        offerIndex = 0

        var modes = [style.mode]
        if style == .rephrase {
            modes += [.formal, .friendly, .shorten]
        }
        for mode in modes {
            let candidate = analyser.transform(original, mode: mode)
            guard candidate != original, candidate != analysed.replacement else { continue }
            add(Offer(replacement: candidate, range: analysed.range, original: original, note: style.label))
        }
        if offers.isEmpty {
            note(aiAvailable ? "Apple Intelligence is thinking…" : "Nothing different to suggest")
        } else {
            showOffer(at: 0)
        }

        guard aiAvailable, let sentence = sentenceProvider?(analysed) else { return }
        Task { @MainActor in
            let rewrites = await AppleIntelligence.alternatives(
                for: sentence.text,
                style: style,
                tone: PoshSettings.shared.tone
            )
            guard ticket == request, isVisible else { return }
            let hadOffers = !offers.isEmpty
            for rewrite in rewrites {
                add(Offer(
                    replacement: rewrite,
                    range: sentence.range,
                    original: sentence.text,
                    note: "\(style.label), for the whole sentence, by Apple Intelligence"
                ))
            }
            if offers.isEmpty {
                note("Nothing different to suggest")
            } else {
                showOffer(at: hadOffers ? offerIndex : 0)
            }
        }
    }

    private func translate(to language: (name: String, identifier: String)) {
        guard let analysed else { return }
        request += 1
        let ticket = request
        let sentence = sentenceProvider?(analysed)
        let source = sentence?.text ?? original
        let range = sentence?.range ?? analysed.range
        note("Translating to \(language.name)…")
        Task { @MainActor in
            let translated = await PoshTranslator.translate(source, to: language.identifier)
            guard ticket == request, isVisible else { return }
            if let translated {
                offers = [Offer(
                    replacement: translated,
                    range: range,
                    original: source,
                    note: "Translated to \(language.name) on this Mac"
                )]
                showOffer(at: 0)
            } else {
                note("\(language.name) needs downloading in System Settings → Language & Region → Translation Languages")
            }
        }
    }

    private func showMenu(from button: NSButton) {
        guard let analysed else { return }
        let menu = NSMenu()
        func add(_ title: String, _ tag: Int, to target: NSMenu) {
            let item = NSMenuItem(title: title, action: #selector(menuAction(_:)), keyEquivalent: "")
            item.tag = tag
            item.target = self
            target.addItem(item)
        }
        add("Rephrase", 1, to: menu)
        add("Shorten", 3, to: menu)
        add("Friendlier", 4, to: menu)
        add("More Formal", 5, to: menu)
        if aiAvailable, sentenceProvider != nil {
            add("Polish Whole Sentence", 7, to: menu)
        }
        menu.addItem(.separator())
        let translate = NSMenuItem(title: "Translate", action: nil, keyEquivalent: "")
        let languages = NSMenu()
        for (index, language) in PoshTranslator.languages.enumerated() {
            add(language.name, 100 + index, to: languages)
        }
        translate.submenu = languages
        menu.addItem(translate)
        menu.addItem(.separator())
        if analysed.kind == .spelling {
            add("Add to Dictionary", 8, to: menu)
        }
        if analysed.kind != .sentence {
            // A whole sentence is not of any one kind, so there is no kind to switch off.
            add("Stop Showing \(analysed.category.displayName) Suggestions", 10, to: menu)
        }
        add("Copy", 9, to: menu)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    @objc private func menuAction(_ sender: NSMenuItem) {
        guard let analysed, let current else { return }
        switch sender.tag {
        case 1:
            startOffers(.rephrase)
        case 3:
            startOffers(.shorten)
        case 4:
            startOffers(.friendlier)
        case 5:
            startOffers(.moreFormal)
        case 7:
            startOffers(.polish)
        case 8:
            hide()
            onAddToDictionary?(analysed)
        case 9:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(current.replacement, forType: .string)
            hide()
        case 10:
            hide()
            onMuteCategory?(analysed.category)
        case 100..<(100 + PoshTranslator.languages.count):
            translate(to: PoshTranslator.languages[sender.tag - 100])
        default:
            break
        }
    }
}
