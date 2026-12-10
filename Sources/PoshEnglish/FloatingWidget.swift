import AppKit
import PoshEnglishCore

/// The small glass bar that sits at the corner of the text field you are
/// typing in.
///
/// At rest it is a short pill: the PoshEnglish mark and either a tick or the
/// number of suggestions. Under the pointer it opens out to show how the
/// text comes across, a rewrite menu and a switch-off menu. Clicking the
/// mark or the number opens the full list, and the bar can be dragged
/// elsewhere in the field if it is in the way; each app remembers where.
@MainActor
final class FloatingWidgetController {
    enum State: Equatable {
        case clear
        case issues(Int)
    }

    /// Opens or closes the full list of suggestions.
    var onClick: (() -> Void)?
    var onRewrite: ((RewriteStyle) -> Void)?
    /// A language's name and identifier.
    var onTranslate: ((String, String) -> Void)?
    var onPause: (() -> Void)?
    /// "Don't check in this app".
    var onBlockApp: (() -> Void)?

    /// How the text comes across, shown when the bar is open.
    var tone: DetectedTone = .neutral {
        didSet { bar.tone = tone }
    }

    /// The app being checked, for the switch-off menu.
    var appName = "This App" {
        didSet { bar.appName = appName }
    }

    /// True while Apple Intelligence is still reading the sentences: the tick
    /// waits, and a fine arc turns in its place.
    var isChecking = false {
        didSet { bar.isChecking = isChecking }
    }

    /// Whose saved position to use: the bundle identifier of the app being checked.
    var placementKey = "" {
        didSet {
            guard oldValue != placementKey else { return }
            offset = Self.savedOffset(for: placementKey)
        }
    }

    private var panel: NSPanel?
    private let bar = WidgetBarView()
    private var anchor = CGRect.zero
    private var collapseTimer: Timer?
    /// How far the bar has been dragged from its usual corner.
    private var offset = CGSize.zero
    private var dragStart = CGSize.zero
    private static let offsetsKey = "barOffsets"

    var isVisible: Bool { panel?.isVisible ?? false }
    var frame: NSRect { panel?.frame ?? .zero }

    init() {
        bar.onMain = { [weak self] in
            self?.onClick?()
        }
        bar.onRewrite = { [weak self] style in
            self?.onRewrite?(style)
        }
        bar.onTranslate = { [weak self] name, identifier in
            self?.onTranslate?(name, identifier)
        }
        bar.onPause = { [weak self] in
            self?.onPause?()
        }
        bar.onBlockApp = { [weak self] in
            self?.onBlockApp?()
        }
        bar.onHover = { [weak self] inside in
            self?.pointerMoved(inside: inside)
        }
        bar.onDragBegan = { [weak self] in
            guard let self else { return }
            self.dragStart = self.offset
        }
        bar.onDrag = { [weak self] delta in
            guard let self else { return }
            self.offset = CGSize(
                width: self.dragStart.width + delta.width,
                height: self.dragStart.height + delta.height
            )
            self.place()
        }
        bar.onDragEnded = { [weak self] in
            self?.saveOffset()
        }
    }

    func show(in elementFrame: CGRect, state: State, summary: String) {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        bar.state = state
        bar.toolTip = summary
        anchor = elementFrame
        place()
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
    }

    func hide() {
        collapseTimer?.invalidate()
        collapseTimer = nil
        bar.isOpen = false
        panel?.orderOut(nil)
    }

    /// Renders the bar closed and open to PNG files. Development aid only.
    func savePreviewImages(to folder: URL) {
        let wasOpen = bar.isOpen
        let wasChecking = bar.isChecking
        let original = bar.state
        let shots: [(String, State, Bool, Bool)] = [
            ("bar-issues.png", .issues(3), false, false),
            ("bar-clear.png", .clear, false, false),
            ("bar-checking.png", .clear, false, true),
            ("bar-open.png", .issues(12), true, false)
        ]
        for (name, state, open, checking) in shots {
            bar.state = state
            bar.isOpen = open
            bar.isChecking = checking
            bar.frame = NSRect(origin: .zero, size: bar.size)
            bar.layoutSubtreeIfNeeded()
            guard let bitmap = bar.bitmapImageRepForCachingDisplay(in: bar.bounds) else { continue }
            bar.cacheDisplay(in: bar.bounds, to: bitmap)
            if let data = bitmap.representation(using: .png, properties: [:]) {
                try? data.write(to: folder.appendingPathComponent(name))
            }
        }
        bar.state = original
        bar.isOpen = wasOpen
        bar.isChecking = wasChecking
        place()
    }

    // MARK: - Private

    /// The bar opens under the pointer and closes a moment after it leaves.
    private func pointerMoved(inside: Bool) {
        collapseTimer?.invalidate()
        collapseTimer = nil
        if inside {
            if !bar.isOpen {
                bar.isOpen = true
                place()
            }
            return
        }
        collapseTimer = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, let panel = self.panel else { return }
                // A menu may have been open; only close once the pointer has really gone.
                if self.bar.isDragging
                    || NSMouseInRect(NSEvent.mouseLocation, panel.frame.insetBy(dx: -4, dy: -4), false) {
                    return
                }
                self.bar.isOpen = false
                self.place()
            }
        }
    }

    /// Sits inside the bottom right corner of the field, growing leftwards when
    /// open, unless it has been dragged somewhere else in the field.
    private func place() {
        guard let panel else { return }
        let size = bar.size
        let multiline = anchor.height >= 64
        let home: NSPoint
        if multiline {
            home = NSPoint(x: anchor.maxX - size.width - 6, y: anchor.minY + 5)
        } else {
            // Single-line fields: at the right-hand end, centred on the line.
            home = NSPoint(x: anchor.maxX - size.width - 2, y: anchor.midY - size.height / 2)
        }
        var origin = NSPoint(x: home.x + offset.width, y: multiline ? home.y + offset.height : home.y)
        // Never outside the field it belongs to, nor off the screen.
        if anchor.width > size.width + 8 {
            origin.x = min(max(origin.x, anchor.minX + 2), anchor.maxX - size.width - 2)
        }
        if multiline {
            origin.y = min(max(origin.y, anchor.minY + 2), anchor.maxY - size.height - 2)
        }
        if let visible = NSScreen.screens.first(where: { $0.frame.intersects(anchor) })?.visibleFrame {
            origin.x = min(max(origin.x, visible.minX + 4), visible.maxX - size.width - 4)
            origin.y = min(max(origin.y, visible.minY + 4), visible.maxY - size.height - 4)
        }
        if bar.isDragging {
            // Remember where the bar really is, not how far the pointer went.
            offset = CGSize(width: origin.x - home.x, height: multiline ? origin.y - home.y : offset.height)
        }
        let frame = NSRect(origin: origin, size: size)
        if abs(panel.frame.minX - frame.minX) > 0.5 || abs(panel.frame.minY - frame.minY) > 0.5
            || abs(panel.frame.width - frame.width) > 0.5 {
            panel.setFrame(frame, display: true)
        }
    }

    private static func savedOffset(for key: String) -> CGSize {
        guard !key.isEmpty,
              let saved = UserDefaults.standard.dictionary(forKey: offsetsKey)?[key] as? [Double],
              saved.count == 2, saved.allSatisfy({ $0.isFinite && abs($0) < 20_000 })
        else { return .zero }
        return CGSize(width: saved[0], height: saved[1])
    }

    private func saveOffset() {
        guard !placementKey.isEmpty else { return }
        var all = UserDefaults.standard.dictionary(forKey: Self.offsetsKey) ?? [:]
        if abs(offset.width) < 3, abs(offset.height) < 3 {
            // Back in its corner: nothing to remember.
            offset = .zero
            all[placementKey] = nil
        } else if all[placementKey] != nil || all.count < 200 {
            all[placementKey] = [Double(offset.width), Double(offset.height)]
        }
        UserDefaults.standard.set(all, forKey: Self.offsetsKey)
        place()
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: bar.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        bar.autoresizingMask = [.width, .height]
        panel.contentView = bar
        return panel
    }
}

/// The bar itself: a glass capsule with the mark, the count or tick and,
/// when open, three small buttons.
@MainActor
final class WidgetBarView: NSView {
    var onMain: (() -> Void)?
    var onRewrite: ((RewriteStyle) -> Void)?
    var onTranslate: ((String, String) -> Void)?
    var onPause: (() -> Void)?
    var onBlockApp: (() -> Void)?
    var onHover: ((Bool) -> Void)?
    var onDragBegan: (() -> Void)?
    /// How far the pointer has moved since the press.
    var onDrag: ((CGSize) -> Void)?
    var onDragEnded: (() -> Void)?

    private(set) var isDragging = false
    private var pressPoint: NSPoint?

    var state: FloatingWidgetController.State = .clear {
        didSet {
            if oldValue != state {
                face.state = state
                updateSpinner()
                needsLayout = true
            }
        }
    }

    var isChecking = false {
        didSet {
            if oldValue != isChecking {
                updateSpinner()
            }
        }
    }

    var tone: DetectedTone = .neutral {
        didSet {
            toneButton.title = tone.emoji
            toneButton.toolTip = "\(tone.label). \(tone.advice)"
        }
    }

    var appName = "This App"

    var isOpen = false {
        didSet {
            guard oldValue != isOpen else { return }
            for button in [toneButton, rewriteButton, powerButton] {
                button.isHidden = !isOpen
            }
            face.isOpen = isOpen
            needsLayout = true
        }
    }

    private let glass = NSVisualEffectView()
    /// Drawn above the glass: the tint, the mark and the count.
    private let face = WidgetFaceView()
    /// Stands in for the tick while the sentences are still being read.
    private let spinner = WidgetSpinnerView()
    private let toneButton = NSButton(title: "🙂", target: nil, action: nil)
    private let rewriteButton = NSButton()
    private let powerButton = NSButton()
    private var trackingArea: NSTrackingArea?

    private let height: CGFloat = 30
    private let margin: CGFloat = 3

    /// The space the count or tick takes.
    private var badgeWidth: CGFloat {
        WidgetFaceView.badgeWidth(for: state)
    }

    private var closedWidth: CGFloat {
        9 + 20 + 6 + badgeWidth + 9
    }

    /// The size the bar wants, closed or open, with a little room for its shadow.
    var size: NSSize {
        NSSize(width: (isOpen ? closedWidth + 4 + 3 * 28 : closedWidth) + margin * 2, height: height + margin * 2)
    }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 70, height: 36))
        glass.material = .popover
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.masksToBounds = true
        addSubview(glass)
        addSubview(face)
        spinner.isHidden = true
        addSubview(spinner)

        toneButton.font = .systemFont(ofSize: 14)
        toneButton.action = #selector(tonePressed)
        rewriteButton.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Rewrite or translate")
        rewriteButton.toolTip = "Rewrite or translate"
        rewriteButton.action = #selector(rewritePressed(_:))
        powerButton.image = NSImage(systemSymbolName: "power", accessibilityDescription: "Pause or switch off here")
        powerButton.toolTip = "Pause, or switch off in this app"
        powerButton.action = #selector(powerPressed(_:))
        for button in [toneButton, rewriteButton, powerButton] {
            button.target = self
            button.isBordered = false
            button.contentTintColor = .secondaryLabelColor
            button.isHidden = true
            addSubview(button)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("PoshEnglish suggestions")
        applyStyle()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applyStyle),
            name: PoshTheme.popUpStyleChanged,
            object: nil
        )
    }

    /// A solid light pill to go with the light cards, or glass.
    @objc private func applyStyle() {
        let glassy = PoshSettings.shared.glassPopUps
        glass.isHidden = !glassy
        appearance = glassy ? nil : NSAppearance(named: .aqua)
        face.isSolid = !glassy
        window?.invalidateShadow()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        let capsule = bounds.insetBy(dx: margin, dy: margin)
        glass.frame = capsule
        glass.layer?.cornerRadius = capsule.height / 2
        face.frame = bounds
        face.divider = closedWidth - 2
        spinner.frame = NSRect(x: capsule.minX + 36, y: capsule.midY - 8, width: 16, height: 16)
        // The buttons run from the right-hand end; the mark and count stay at the left.
        var x = capsule.maxX - 8 - 24
        for button in [powerButton, rewriteButton, toneButton] {
            button.frame = NSRect(x: x, y: capsule.minY + 3, width: 24, height: capsule.height - 6)
            x -= 28
        }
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
        onHover?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHover?(false)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    // A click opens the list; a drag moves the bar.
    override func mouseDown(with event: NSEvent) {
        pressPoint = NSEvent.mouseLocation
        isDragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pressPoint else { return }
        let now = NSEvent.mouseLocation
        let delta = CGSize(width: now.x - pressPoint.x, height: now.y - pressPoint.y)
        if !isDragging {
            guard abs(delta.width) > 4 || abs(delta.height) > 4 else { return }
            isDragging = true
            onDragBegan?()
        }
        onDrag?(delta)
    }

    override func mouseUp(with event: NSEvent) {
        guard let pressPoint else { return }
        // Where the pointer ended, in case its last movement was not reported.
        let now = NSEvent.mouseLocation
        let delta = CGSize(width: now.x - pressPoint.x, height: now.y - pressPoint.y)
        if !isDragging, abs(delta.width) > 4 || abs(delta.height) > 4 {
            isDragging = true
            onDragBegan?()
        }
        if isDragging {
            onDrag?(delta)
            self.pressPoint = nil
            isDragging = false
            onDragEnded?()
        } else {
            self.pressPoint = nil
            onMain?()
        }
    }

    override func accessibilityPerformPress() -> Bool {
        onMain?()
        return true
    }

    /// The arc shows only where the tick would be: a count stays as it is.
    private func updateSpinner() {
        let waiting = isChecking && state == .clear
        face.isWaiting = waiting
        spinner.isHidden = !waiting
        spinner.isSpinning = waiting
    }

    // MARK: - Buttons

    @objc private func tonePressed() {
        onMain?()
    }

    @objc private func rewritePressed(_ sender: NSButton) {
        let menu = NSMenu()
        func add(_ title: String, _ tag: Int, to target: NSMenu) {
            let item = NSMenuItem(title: title, action: #selector(rewriteChosen(_:)), keyEquivalent: "")
            item.tag = tag
            item.target = self
            target.addItem(item)
        }
        add("Polish", 1, to: menu)
        add("Rephrase", 2, to: menu)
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
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 6), in: sender)
        onHover?(false)
    }

    @objc private func rewriteChosen(_ sender: NSMenuItem) {
        let styles: [Int: RewriteStyle] = [1: .polish, 2: .rephrase, 3: .shorten, 4: .friendlier, 5: .moreFormal]
        if let style = styles[sender.tag] {
            onRewrite?(style)
        } else if PoshTranslator.languages.indices.contains(sender.tag - 100) {
            let language = PoshTranslator.languages[sender.tag - 100]
            onTranslate?(language.name, language.identifier)
        }
    }

    @objc private func powerPressed(_ sender: NSButton) {
        let menu = NSMenu()
        let pause = NSMenuItem(title: "Pause for 1 Hour", action: #selector(pauseChosen), keyEquivalent: "")
        pause.target = self
        menu.addItem(pause)
        let block = NSMenuItem(title: "Don’t Check in \(appName)", action: #selector(blockChosen), keyEquivalent: "")
        block.target = self
        menu.addItem(block)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 6), in: sender)
        onHover?(false)
    }

    @objc private func pauseChosen() {
        onPause?()
    }

    @objc private func blockChosen() {
        onBlockApp?()
    }
}

/// What is drawn on the bar's glass: a faint tint, the PoshEnglish mark, and
/// a tick or the number of suggestions. Clicks pass through to the bar.
@MainActor
final class WidgetFaceView: NSView {
    var state: FloatingWidgetController.State = .clear {
        didSet { needsDisplay = true }
    }

    var isOpen = false {
        didSet { needsDisplay = true }
    }

    /// True while the tick is held back for a check that is still running.
    var isWaiting = false {
        didSet {
            if oldValue != isWaiting {
                needsDisplay = true
            }
        }
    }

    /// A solid light pill rather than glass.
    var isSolid = false {
        didSet {
            if oldValue != isSolid {
                needsDisplay = true
            }
        }
    }

    /// Where the hairline between the count and the buttons goes.
    var divider: CGFloat = 0

    private let margin: CGFloat = 3

    static func badgeWidth(for state: FloatingWidgetController.State) -> CGFloat {
        if case .issues(let count) = state {
            return count > 99 ? 32 : (count > 9 ? 26 : 20)
        }
        return 18
    }

    private var badgeWidth: CGFloat {
        WidgetFaceView.badgeWidth(for: state)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let capsule = bounds.insetBy(dx: margin, dy: margin)
        let shape = NSBezierPath(roundedRect: capsule, xRadius: capsule.height / 2, yRadius: capsule.height / 2)

        if isSolid {
            // A plain light pill with a fine grey edge.
            NSColor.white.setFill()
            shape.fill()
            NSColor.black.withAlphaComponent(0.16).setStroke()
        } else {
            // A faint sea-glass tint over the blurred backdrop, and a fine bright rim.
            let tint = NSGradient(colors: [
                PoshTheme.seaGlassTint.withAlphaComponent(0.4),
                PoshTheme.seaGlass.withAlphaComponent(0.14)
            ])
            tint?.draw(in: shape, angle: -60)
            NSColor.white.withAlphaComponent(0.55).setStroke()
        }
        shape.lineWidth = 1
        shape.stroke()

        // The mark.
        let mark = NSRect(x: capsule.minX + 9, y: capsule.midY - 10, width: 20, height: 20)
        PoshGlyph.stroke(in: mark, color: PoshTheme.glyph)

        // A tick when all is well, otherwise the number of suggestions.
        let badgeX = mark.maxX + 6
        switch state {
        case .clear where isWaiting:
            // The turning arc is a view of its own, above this one.
            break
        case .clear:
            let dot = NSRect(x: badgeX + 1, y: capsule.midY - 8, width: 16, height: 16)
            PoshTheme.mint.setFill()
            NSBezierPath(ovalIn: dot).fill()
            let tick = NSBezierPath()
            tick.move(to: NSPoint(x: dot.minX + 4.2, y: dot.midY - 0.2))
            tick.line(to: NSPoint(x: dot.minX + 7, y: dot.minY + 4.8))
            tick.line(to: NSPoint(x: dot.maxX - 4, y: dot.maxY - 4.8))
            tick.lineWidth = 1.6
            tick.lineCapStyle = .round
            tick.lineJoinStyle = .round
            PoshTheme.mintInk.setStroke()
            tick.stroke()
        case .issues(let count):
            let label = count > 99 ? "99+" : "\(count)"
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: PoshTheme.amberInk
            ]
            let textSize = label.size(withAttributes: attributes)
            let badge = NSRect(x: badgeX, y: capsule.midY - 9, width: badgeWidth, height: 18)
            PoshTheme.amber.setFill()
            NSBezierPath(roundedRect: badge, xRadius: 9, yRadius: 9).fill()
            label.draw(
                at: NSPoint(x: badge.midX - textSize.width / 2, y: badge.midY - textSize.height / 2),
                withAttributes: attributes
            )
        }

        if isOpen {
            // A hairline between the count and the buttons.
            NSColor.separatorColor.setFill()
            NSRect(x: capsule.minX + divider, y: capsule.minY + 7, width: 1, height: capsule.height - 14).fill()
        }
    }
}

/// A fine arc that turns where the tick will be, while the sentences are
/// still being read. Core Animation turns it, so the app does no work for
/// each frame; with Reduce Motion on it stays still.
@MainActor
final class WidgetSpinnerView: NSView {
    private let arc = CAShapeLayer()

    var isSpinning = false {
        didSet {
            guard oldValue != isSpinning else { return }
            arc.removeAnimation(forKey: "turn")
            guard isSpinning, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.fromValue = 0
            turn.toValue = -2 * Double.pi
            turn.duration = 1.0
            turn.repeatCount = .infinity
            arc.add(turn, forKey: "turn")
        }
    }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 16, height: 16))
        wantsLayer = true
        arc.fillColor = nil
        arc.lineWidth = 1.8
        arc.lineCap = .round
        arc.strokeStart = 0
        arc.strokeEnd = 0.72
        layer?.addSublayer(arc)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func layout() {
        super.layout()
        arc.frame = bounds
        arc.path = CGPath(ellipseIn: bounds.insetBy(dx: 2, dy: 2), transform: nil)
        tint()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        tint()
    }

    private func tint() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            arc.strokeColor = PoshTheme.glyph.cgColor
        }
    }
}
