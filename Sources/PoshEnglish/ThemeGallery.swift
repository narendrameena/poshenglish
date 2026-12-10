import AppKit

/// One theme in the gallery: a small picture of its paper, ink, colours and
/// typeface, with its name underneath. Click it to use that theme.
@MainActor
final class ThemeSwatch: NSView {
    static let size = NSSize(width: 112, height: 96)

    private let theme: WindowTheme
    var onChoose: (() -> Void)?

    init(theme: WindowTheme) {
        self.theme = theme
        super.init(frame: NSRect(origin: .zero, size: ThemeSwatch.size))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: ThemeSwatch.size.width).isActive = true
        heightAnchor.constraint(equalToConstant: ThemeSwatch.size.height).isActive = true
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("\(theme.name) theme")
        toolTip = theme.name
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let selected = PoshTheme.theme.id == theme.id
        let card = NSRect(x: 4, y: 4, width: bounds.width - 8, height: 66)
        let shape = NSBezierPath(roundedRect: card, xRadius: 11, yRadius: 11)

        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        theme.paper.setFill()
        card.fill()
        // The review panel, as a strip down the right.
        theme.sidebar.setFill()
        NSRect(x: card.maxX - 30, y: card.minY, width: 30, height: card.height).fill()
        if let rule = theme.rule {
            rule.setFill()
            for line in 0..<3 {
                NSRect(x: card.minX, y: card.minY + 26 + CGFloat(line) * 14, width: card.width - 30, height: 1).fill()
            }
        }
        // A word in the theme's own hand.
        let sample = NSAttributedString(string: "Aa", attributes: [
            .font: theme.font(21, weight: .medium),
            .foregroundColor: theme.ink
        ])
        let height = sample.size().height
        sample.draw(at: NSPoint(x: card.minX + 10, y: card.minY + (40 - height) / 2 + 2))
        // The two tab colours.
        theme.accent.setFill()
        NSBezierPath(ovalIn: NSRect(x: card.minX + 11, y: card.maxY - 17, width: 9, height: 9)).fill()
        theme.second.setFill()
        NSBezierPath(ovalIn: NSRect(x: card.minX + 24, y: card.maxY - 17, width: 9, height: 9)).fill()
        NSGraphicsContext.restoreGraphicsState()

        if selected {
            theme.accent.setStroke()
            let ring = NSBezierPath(roundedRect: card.insetBy(dx: -1.5, dy: -1.5), xRadius: 12.5, yRadius: 12.5)
            ring.lineWidth = 2.5
            ring.stroke()
        } else {
            NSColor.separatorColor.setStroke()
            shape.lineWidth = 1
            shape.stroke()
        }

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let name = NSAttributedString(string: theme.name, attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: selected ? .semibold : .regular),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph
        ])
        name.draw(in: NSRect(x: 0, y: card.maxY + 6, width: bounds.width, height: 16))
    }

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onChoose?()
    }

    override func accessibilityPerformPress() -> Bool {
        onChoose?()
        return true
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}

/// The theme collection, shown from the palette button in the title bar.
/// Choosing a theme changes the window straight away and is remembered.
@MainActor
final class ThemeGalleryController: NSViewController {
    private var swatches: [ThemeSwatch] = []

    override func loadView() {
        let title = NSTextField(labelWithString: "Themes")
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        let hint = NSTextField(labelWithString: "Choose how your pages look.")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor

        let grid = NSStackView()
        grid.orientation = .vertical
        grid.alignment = .leading
        grid.spacing = 6
        var row = NSStackView()
        for (index, theme) in WindowTheme.all.enumerated() {
            if index % 3 == 0 {
                row = NSStackView()
                row.orientation = .horizontal
                row.spacing = 6
                grid.addArrangedSubview(row)
            }
            let swatch = ThemeSwatch(theme: theme)
            swatch.onChoose = { [weak self] in
                PoshTheme.select(theme)
                self?.swatches.forEach { $0.needsDisplay = true }
            }
            swatches.append(swatch)
            row.addArrangedSubview(swatch)
        }

        let stack = NSStackView(views: [title, hint, grid])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.setCustomSpacing(10, after: hint)
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 12, right: 14)
        view = stack
    }
}
