import AppKit

/// A floating sheet of glass with rounded corners: Liquid Glass on macOS 26
/// and later, frosted glass before that. Its tint follows the theme.
@MainActor
final class GlassPane: NSView {
    /// Put the pane's contents in here.
    let content = NSView()

    private let tint: @MainActor () -> NSColor
    private var wash: TintedView?

    init(cornerRadius: CGFloat, tint: @escaping @MainActor () -> NSColor) {
        self.tint = tint
        super.init(frame: .zero)
        content.translatesAutoresizingMaskIntoConstraints = false

        let surface: NSView
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = cornerRadius
            glass.tintColor = tint()
            glass.contentView = content
            surface = glass
        } else {
            let frost = NSVisualEffectView()
            frost.material = .popover
            frost.blendingMode = .withinWindow
            frost.state = .active
            frost.wantsLayer = true
            frost.layer?.cornerRadius = cornerRadius
            frost.layer?.cornerCurve = .continuous
            frost.layer?.masksToBounds = true
            let wash = TintedView(themed: tint)
            wash.translatesAutoresizingMaskIntoConstraints = false
            frost.addSubview(wash)
            frost.addSubview(content)
            GlassPane.pin(wash, to: frost)
            self.wash = wash
            surface = frost
        }
        surface.translatesAutoresizingMaskIntoConstraints = false
        addSubview(surface)
        GlassPane.pin(surface, to: self)
        GlassPane.pin(content, to: surface)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Takes the tint afresh, after the theme or the Mac's appearance changes.
    func refresh() {
        if #available(macOS 26.0, *) {
            for case let glass as NSGlassEffectView in subviews {
                glass.tintColor = tint()
            }
        }
        wash?.needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refresh()
    }

    private static func pin(_ view: NSView, to container: NSView) {
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            view.topAnchor.constraint(equalTo: container.topAnchor),
            view.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
    }
}

/// A soft glow in the current tab's colour, fading down from the top of the
/// page. It is how you can tell Draft from Rewrite at a glance.
@MainActor
final class AuraView: NSView {
    var color: NSColor = .clear {
        didSet { needsDisplay = true }
    }

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        let glow = NSGradient(colorsAndLocations:
            (color.withAlphaComponent(0.30), 0),
            (color.withAlphaComponent(0.10), 0.42),
            (color.withAlphaComponent(0), 1)
        )
        // From the top edge downwards.
        glow?.draw(in: bounds, angle: -90)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

/// One of the two tabs in the title bar.
@MainActor
final class TabButton: NSButton {
    var tint: NSColor = .controlAccentColor {
        didSet { refresh() }
    }

    var isOn = false {
        didSet { refresh() }
    }

    private let name: String

    init(name: String, target: AnyObject, action: Selector) {
        self.name = name
        super.init(frame: .zero)
        self.target = target
        self.action = action
        isBordered = false
        setButtonType(.momentaryChange)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 104).isActive = true
        heightAnchor.constraint(equalToConstant: 26).isActive = true
        setAccessibilityRole(.radioButton)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func refresh() {
        layer?.backgroundColor = isOn ? tint.cgColor : NSColor.clear.cgColor
        attributedTitle = NSAttributedString(string: name, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: isOn ? .semibold : .medium),
            .foregroundColor: isOn ? NSColor.white : NSColor.secondaryLabelColor
        ])
        setAccessibilityValue(isOn ? 1 : 0)
    }
}

/// The two tabs, as a pill in the title bar. The tab in use is filled with
/// its own colour, whether or not the window is in front.
@MainActor
final class TabSwitcher: NSView {
    var onSelect: ((Int) -> Void)?

    var selected = 0 {
        didSet {
            for (index, button) in buttons.enumerated() {
                button.isOn = index == selected
            }
        }
    }

    private var buttons: [TabButton] = []

    init(names: [String], hints: [String]) {
        super.init(frame: .zero)
        let track = TintedView(themed: { NSColor.labelColor.withAlphaComponent(0.08) })
        track.layer?.cornerRadius = 15
        track.layer?.cornerCurve = .continuous
        track.translatesAutoresizingMaskIntoConstraints = false
        addSubview(track)

        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 2
        row.translatesAutoresizingMaskIntoConstraints = false
        for (index, name) in names.enumerated() {
            let button = TabButton(name: name, target: self, action: #selector(pressed(_:)))
            button.tag = index
            button.toolTip = hints.indices.contains(index) ? hints[index] : nil
            buttons.append(button)
            row.addArrangedSubview(button)
        }
        track.addSubview(row)
        NSLayoutConstraint.activate([
            track.leadingAnchor.constraint(equalTo: leadingAnchor),
            track.trailingAnchor.constraint(equalTo: trailingAnchor),
            track.topAnchor.constraint(equalTo: topAnchor),
            track.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.leadingAnchor.constraint(equalTo: track.leadingAnchor, constant: 2),
            row.trailingAnchor.constraint(equalTo: track.trailingAnchor, constant: -2),
            row.topAnchor.constraint(equalTo: track.topAnchor, constant: 2),
            row.bottomAnchor.constraint(equalTo: track.bottomAnchor, constant: -2)
        ])
        selected = 0
        buttons.first?.isOn = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The colour of each tab when it is the one in use.
    func setTints(_ tints: [NSColor]) {
        for (index, button) in buttons.enumerated() where tints.indices.contains(index) {
            button.tint = tints[index]
        }
    }

    @objc private func pressed(_ sender: TabButton) {
        selected = sender.tag
        onSelect?(sender.tag)
    }
}
