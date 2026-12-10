import AppKit

/// The Everywhere switch: a plain rounded button with a small status dot.
@MainActor
final class EverywhereStatusButton: NSButton {
    var isMonitoring = false {
        didSet { updateAppearance() }
    }

    /// Asked for, but macOS has not been told to allow it yet.
    var isWaiting = false {
        didSet { updateAppearance() }
    }

    init() {
        super.init(frame: .zero)
        bezelStyle = .rounded
        imagePosition = .imageLeading
        imageHugsTitle = true
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func updateAppearance() {
        if isMonitoring {
            title = "Everywhere on"
            image = EverywhereStatusButton.dot(.systemGreen)
            toolTip = "On. PoshEnglish is checking text fields in other apps, on this Mac only. Passwords and secure fields are skipped."
        } else if isWaiting {
            title = "Allow Everywhere…"
            image = EverywhereStatusButton.dot(.systemOrange)
            toolTip = "Waiting for permission. Click, then switch PoshEnglish on under Privacy & Security → Accessibility. It starts by itself once allowed."
        } else {
            title = "Everywhere off"
            image = EverywhereStatusButton.dot(.tertiaryLabelColor)
            toolTip = "Off. Click to get suggestions in other apps as you type."
        }
    }

    private static func dot(_ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 8, height: 8), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5)).fill()
            return true
        }
    }
}
