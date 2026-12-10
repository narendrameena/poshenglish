import AppKit

@MainActor
final class WelcomeWindowController: NSWindowController {
    var onContinue: (() -> Void)?

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 480),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isOpaque = false
        window.backgroundColor = .clear
        // The welcome is painted in fixed light colours, so its text must be too.
        window.appearance = NSAppearance(named: .aqua)
        window.center()
        super.init(window: window)
        window.contentView = makeContent()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func makeContent() -> NSView {
        let glass = GlassView(material: .underWindowBackground)
        glass.layer?.cornerRadius = 24
        addGlassBorder(to: glass, cornerRadius: 24)

        let backdrop = LiquidBackgroundView()
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        glass.addSubview(backdrop)

        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 88).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 88).isActive = true

        let eyebrow = NSTextField(labelWithString: "A QUIETER WAY TO WRITE")
        eyebrow.font = .systemFont(ofSize: 10, weight: .bold)
        eyebrow.textColor = PoshTheme.seaGlassDeep
        eyebrow.alignment = .center

        let title = NSTextField(labelWithString: "Welcome to PoshEnglish")
        title.font = .systemFont(ofSize: 30, weight: .medium)
        title.alignment = .center

        let intro = NSTextField(wrappingLabelWithString: "Clear, gracious British English—shaped gently as you write, without sending your words away.")
        intro.font = .systemFont(ofSize: 14)
        intro.textColor = .secondaryLabelColor
        intro.alignment = .center
        intro.preferredMaxLayoutWidth = 430

        let cards = NSStackView(views: [
            welcomeCard("wand.and.stars", "Polish with ease", "A nudge for spelling, flow and polite British phrasing."),
            welcomeCard("globe.europe.africa", "Wherever you write", "Opt into Everywhere mode for supported Mac apps."),
            welcomeCard("lock.shield", "Private by design", "Checking stays on this Mac. Passwords and secrets are skipped.")
        ])
        cards.orientation = .horizontal
        cards.spacing = 12
        cards.distribution = .fillEqually

        let begin = NSButton(title: "Begin writing beautifully", target: self, action: #selector(continuePressed))
        begin.bezelStyle = .rounded
        begin.controlSize = .large
        begin.keyEquivalent = "\r"

        let footnote = NSTextField(labelWithString: "PoshEnglish · On-device · British English")
        footnote.font = .systemFont(ofSize: 10)
        footnote.textColor = .tertiaryLabelColor
        footnote.alignment = .center

        let stack = NSStackView(views: [icon, eyebrow, title, intro, cards, begin, footnote])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 30, left: 30, bottom: 24, right: 30)
        stack.translatesAutoresizingMaskIntoConstraints = false
        glass.addSubview(stack)
        NSLayoutConstraint.activate([
            backdrop.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
            backdrop.topAnchor.constraint(equalTo: glass.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: glass.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
            stack.topAnchor.constraint(equalTo: glass.topAnchor),
            stack.bottomAnchor.constraint(equalTo: glass.bottomAnchor)
        ])
        return glass
    }

    private func welcomeCard(_ symbol: String, _ title: String, _ body: String) -> NSView {
        let image = NSImageView(
            image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage()
        )
        image.contentTintColor = PoshTheme.seaGlassDeep
        let heading = NSTextField(labelWithString: title)
        heading.font = .systemFont(ofSize: 12, weight: .semibold)
        let copy = NSTextField(wrappingLabelWithString: body)
        copy.font = .systemFont(ofSize: 11)
        copy.textColor = .secondaryLabelColor
        copy.preferredMaxLayoutWidth = 140
        let card = NSStackView(views: [image, heading, copy])
        card.orientation = .vertical
        card.alignment = .leading
        card.spacing = 7
        card.edgeInsets = NSEdgeInsets(top: 13, left: 13, bottom: 13, right: 13)
        card.wantsLayer = true
        card.layer?.cornerRadius = 14
        card.layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.56).cgColor
        card.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.16).cgColor
        card.layer?.borderWidth = 1
        return card
    }

    @objc private func continuePressed() {
        UserDefaults.standard.set(true, forKey: "hasSeenWelcome")
        close()
        onContinue?()
    }
}
