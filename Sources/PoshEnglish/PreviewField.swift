import AppKit

/// A stand-in for a text field in another app, for the preview only. It
/// shows the sample text, and says where any part of that text is on screen,
/// as an app does when it is asked through Accessibility. The underlines and
/// the P signs of the preview are placed from its answers, so they can be
/// seen against real words without Accessibility access.
@MainActor
final class PreviewField {
    private let panel: NSPanel
    private let textView: NSTextView

    /// - Parameter frame: Where the field goes, on screen.
    init(text: String, frame: CGRect) {
        panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        // Over ordinary windows, and under everything PoshEnglish lays on top of a field.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1)
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        let box = NSView(frame: NSRect(origin: .zero, size: frame.size))
        box.wantsLayer = true
        box.layer?.backgroundColor = NSColor.white.cgColor
        box.layer?.cornerRadius = 10
        box.layer?.cornerCurve = .continuous
        box.layer?.borderWidth = 1
        box.layer?.borderColor = NSColor.black.withAlphaComponent(0.12).cgColor

        textView = NSTextView(frame: box.bounds.insetBy(dx: 16, dy: 14))
        textView.isEditable = false
        textView.isSelectable = false
        textView.drawsBackground = false
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.font = .systemFont(ofSize: 14)
        textView.textColor = NSColor(srgbRed: 0.11, green: 0.12, blue: 0.13, alpha: 1)
        textView.string = text
        box.addSubview(textView)
        panel.contentView = box
        panel.orderFrontRegardless()
    }

    /// The field, on screen.
    var frame: CGRect {
        panel.frame
    }

    /// Where some of the text is on screen. Nil if it is not there to be found.
    func bounds(for range: NSRange) -> CGRect? {
        guard let layout = textView.layoutManager,
              let container = textView.textContainer,
              range.location >= 0, range.length > 0,
              NSMaxRange(range) <= (textView.string as NSString).length else { return nil }
        layout.ensureLayout(for: container)
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
        rect.origin.x += textView.textContainerOrigin.x
        rect.origin.y += textView.textContainerOrigin.y
        return panel.convertToScreen(textView.convert(rect, to: nil))
    }

    func close() {
        panel.orderOut(nil)
    }
}
