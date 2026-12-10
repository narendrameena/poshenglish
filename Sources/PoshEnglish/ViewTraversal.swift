import AppKit
import PoshEnglishCore

extension NSView {
    func recursiveCompactMap<T>(_ transform: (NSView) -> T?) -> [T] {
        var values = [T]()
        if let value = transform(self) {
            values.append(value)
        }
        for child in subviews {
            values.append(contentsOf: child.recursiveCompactMap(transform))
        }
        return values
    }
}

@MainActor
final class ClickableSuggestionCard: NSStackView {
    private let baseAlpha: CGFloat = 0.92

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.opacity = Float(baseAlpha)
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseEntered(with event: NSEvent) {
        animate(alpha: 1, scale: 1.01)
    }

    override func mouseExited(with event: NSEvent) {
        animate(alpha: baseAlpha, scale: 1)
    }

    private func animate(alpha: CGFloat, scale: CGFloat) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            alphaValue = alpha
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = alpha
            layer?.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        }
    }
}

@MainActor
final class InteractiveSuggestionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var acceptsFirstResponder: Bool { true }
}

@MainActor
final class ReplacementControl: NSButton {
    let suggestion: WritingSuggestion
    var displayedText: String

    init(suggestion: WritingSuggestion) {
        self.suggestion = suggestion
        self.displayedText = suggestion.replacement
        super.init(frame: .zero)
        title = suggestion.replacement
        bezelStyle = .regularSquare
        isBordered = false
        alignment = .left
        lineBreakMode = .byWordWrapping
        font = .systemFont(ofSize: 13, weight: .medium)
        contentTintColor = .labelColor
        toolTip = "Click to replace the incorrect word or sentence."
    }

    func setReplacement(_ text: String) {
        displayedText = text
        title = text
        needsDisplay = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
