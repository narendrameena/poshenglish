import AppKit

/// The small P signs that sit at the start of sentences with something to
/// put right in them. Click one and the sentence's card opens.
///
/// Each sign is a tiny window of its own, because it has to take a click
/// while everything round it lets clicks through to the app underneath.
/// There are only ever a few, and they are kept and used again.
@MainActor
final class SentenceSigns {
    struct Sign: Equatable {
        /// Where the sentence starts in the text. It tells the signs apart.
        let key: Int
        /// The sentence's first letter, on screen.
        let letter: CGRect
        /// How many suggestions the sentence has.
        let count: Int
        /// Whether its card is open.
        let isOpen: Bool
    }

    /// A sign was clicked. The number is its sentence's `key`.
    var onClick: ((Int) -> Void)?
    /// For the self-test: the signs are there to be pressed, but not to be seen.
    var isQuiet = false

    private var panels: [NSPanel] = []
    private var shown: [Sign] = []
    private var field: CGRect?

    var isVisible: Bool { !shown.isEmpty }
    var count: Int { shown.count }

    // MARK: - Where a sign goes

    /// Room round the sign inside its window, for the ring it wears while its card is open.
    private static let margin: CGFloat = 3

    /// A sign is a little over half as tall as the line it belongs to.
    static func diameter(forLine height: CGFloat) -> CGFloat {
        min(13, max(9, (height * 0.58).rounded()))
    }

    /// Where the sign for a sentence goes: at the top left corner of its
    /// first letter, astride the top of the line. That puts it in the space
    /// before the letter and in the gap between this line and the one
    /// above, where there is next to nothing to cover: the full stop of the
    /// sentence before sits well below it.
    /// - Parameter field: The text field. The sign may hang over its edge by
    ///   half its width, but no further.
    static func disc(for letter: CGRect, in field: CGRect? = nil) -> CGRect {
        let size = diameter(forLine: letter.height)
        var x = letter.minX - size * 0.92
        if let field {
            x = max(x, field.minX - size * 0.5)
        }
        return CGRect(x: x.rounded(), y: (letter.maxY - size * 0.6).rounded(), width: size, height: size)
    }

    // MARK: - Showing

    /// Shows these signs and no others.
    func show(_ signs: [Sign], in field: CGRect? = nil) {
        guard signs != shown || field != self.field else { return }
        guard !signs.isEmpty else {
            hide()
            return
        }
        self.field = field
        for (index, sign) in signs.enumerated() {
            if index == panels.count {
                panels.append(makePanel())
            }
            let panel = panels[index]
            guard let view = panel.contentView as? SentenceSignView else { continue }
            let disc = SentenceSigns.disc(for: sign.letter, in: field)
            let frame = disc.insetBy(dx: -SentenceSigns.margin, dy: -SentenceSigns.margin)
            view.show(sign, diameter: disc.width)
            if panel.frame != frame {
                panel.setFrame(frame, display: false)
            }
            view.needsDisplay = true
            if !panel.isVisible {
                panel.alphaValue = isQuiet ? 0 : 1
                panel.orderFrontRegardless()
            }
        }
        for panel in panels.dropFirst(signs.count) where panel.isVisible {
            putAway(panel)
        }
        shown = signs
    }

    func hide() {
        guard !shown.isEmpty else { return }
        for panel in panels where panel.isVisible {
            putAway(panel)
        }
        shown = []
        field = nil
    }

    /// Puts the signs in front of the underlines again, after the
    /// underlines have come back from being hidden.
    func raise() {
        for panel in panels where panel.isVisible {
            panel.orderFrontRegardless()
        }
    }

    /// Takes a sign off the screen. It forgets the pointer, which may have
    /// been resting on it: no word comes that the pointer has left a window
    /// that is no longer there.
    private func putAway(_ panel: NSPanel) {
        panel.orderOut(nil)
        (panel.contentView as? SentenceSignView)?.forgetPointer()
    }

    /// Where a sign is on screen: the round part that is drawn.
    func frame(of key: Int) -> CGRect? {
        guard let index = shown.firstIndex(where: { $0.key == key }), panels.indices.contains(index) else {
            return nil
        }
        return panels[index].frame.insetBy(dx: SentenceSigns.margin, dy: SentenceSigns.margin)
    }

    /// For the self-test: presses the pointer on a sign and lets go, either
    /// still on it or after sliding off it. The press goes through the
    /// sign's window, as a real click does.
    func press(_ key: Int, releasingInside: Bool = true) {
        guard let index = shown.firstIndex(where: { $0.key == key }), panels.indices.contains(index) else {
            return
        }
        let panel = panels[index]
        let inside = NSPoint(x: panel.frame.width / 2, y: panel.frame.height / 2)
        let outside = NSPoint(x: inside.x, y: -40)
        func event(_ type: NSEvent.EventType, at point: NSPoint) -> NSEvent? {
            NSEvent.mouseEvent(
                with: type,
                location: point,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 1
            )
        }
        guard let down = event(.leftMouseDown, at: inside),
              let up = event(.leftMouseUp, at: releasingInside ? inside : outside) else { return }
        panel.sendEvent(down)
        panel.sendEvent(up)
    }

    // MARK: - Private

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 20, height: 20),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        // The same level as the underlines and the cards. The signs are
        // kept over the underlines by `raise`, and are never shown where a
        // card, the bar or the list is, so nothing else needs ordering.
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        let view = SentenceSignView()
        view.onClick = { [weak self] key in
            self?.onClick?(key)
        }
        panel.contentView = view
        return panel
    }
}

/// One sign: a small round badge with the PoshEnglish P on it.
@MainActor
final class SentenceSignView: NSView {
    var onClick: ((Int) -> Void)?

    private var key = 0
    private var diameter: CGFloat = 12
    private var isOpen = false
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

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 20, height: 20))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(_ sign: SentenceSigns.Sign, diameter: CGFloat) {
        if key != sign.key {
            // A window used again for another sentence starts afresh.
            isHovered = false
            isPressed = false
        }
        key = sign.key
        self.diameter = diameter
        isOpen = sign.isOpen
        let what = sign.count == 1 ? "1 suggestion" : "\(sign.count) suggestions"
        toolTip = sign.isOpen ? "Close" : "This sentence has \(what). Click to see it put right."
        setAccessibilityLabel("Sentence with \(what)")
        setAccessibilityHelp("Shows the sentence put right.")
    }

    /// The sign is going off the screen: it is neither pointed at nor pressed.
    func forgetPointer() {
        isHovered = false
        isPressed = false
    }

    private var disc: NSRect {
        NSRect(
            x: bounds.midX - diameter / 2,
            y: bounds.midY - diameter / 2,
            width: diameter,
            height: diameter
        )
    }

    private func isOnDisc(_ point: NSPoint) -> Bool {
        // A little more than what is drawn, since the sign is small.
        let reach = diameter / 2 + 2
        let x = point.x - bounds.midX
        let y = point.y - bounds.midY
        return x * x + y * y <= reach * reach
    }

    override var isOpaque: Bool { false }

    // Only the badge itself takes a click, not the corners of its window.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview else { return nil }
        return isOnDisc(convert(point, from: superview)) ? self : nil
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
        isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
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
        // A press that slides off the sign before letting go does nothing.
        if isOnDisc(convert(event.locationInWindow, from: nil)) {
            onClick?(key)
        }
    }

    override func resetCursorRects() {
        addCursorRect(disc, cursor: .pointingHand)
    }

    override func accessibilityPerformPress() -> Bool {
        onClick?(key)
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let disc = self.disc
        if isOpen {
            // Open: a soft ring round it, tying it to the card underneath.
            let ring = NSBezierPath(ovalIn: disc.insetBy(dx: -1.5, dy: -1.5))
            PoshTheme.seaGlass.withAlphaComponent(0.4).setStroke()
            ring.lineWidth = 2
            ring.stroke()
        }
        let deep = isPressed || isOpen || isHovered
        (deep ? PoshTheme.seaGlassDeep : PoshTheme.seaGlass).setFill()
        NSBezierPath(ovalIn: disc).fill()
        // A fine pale edge, so the sign stands clear of dark text and dark fields.
        let edge = NSBezierPath(ovalIn: disc.insetBy(dx: 0.5, dy: 0.5))
        NSColor.white.withAlphaComponent(0.6).setStroke()
        edge.lineWidth = 1
        edge.stroke()
        PoshGlyph.letter(in: disc.insetBy(dx: diameter * 0.21, dy: diameter * 0.19), color: .white)
    }
}
