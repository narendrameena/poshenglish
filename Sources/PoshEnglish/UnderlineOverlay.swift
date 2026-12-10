import AppKit

/// Draws every underline in one transparent, click-through window, instead of
/// one window per underline.
@MainActor
final class UnderlineOverlay {
    struct Mark {
        /// The underlined words, in screen coordinates.
        let rect: CGRect
        let color: NSColor
    }

    private var panel: NSPanel?
    private let view = UnderlineView()

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    /// - Parameter highlighted: The words whose card is open. They get a soft
    ///   wash of their colour, tying the card to the words it is about.
    func show(_ marks: [Mark], highlighted: [Mark] = []) {
        guard var area = marks.first?.rect else {
            hide()
            return
        }
        for mark in marks.dropFirst() {
            area = area.union(mark.rect)
        }
        let frame = area.insetBy(dx: -4, dy: -6).integral

        let panel = self.panel ?? makePanel()
        self.panel = panel
        view.segments = marks.map {
            UnderlineView.Segment(
                rect: $0.rect.offsetBy(dx: -frame.minX, dy: -frame.minY),
                color: $0.color
            )
        }
        if panel.frame != frame {
            panel.setFrame(frame, display: false)
        }
        view.highlights = highlighted.map {
            UnderlineView.Segment(
                rect: $0.rect.offsetBy(dx: -frame.minX, dy: -frame.minY),
                color: $0.color
            )
        }
        view.frame = NSRect(origin: .zero, size: frame.size)
        view.needsDisplay = true
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.hasShadow = false
        panel.backgroundColor = .clear
        panel.level = .floating
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.contentView = view
        return panel
    }
}

@MainActor
final class UnderlineView: NSView {
    struct Segment {
        let rect: NSRect
        let color: NSColor
    }

    var segments: [Segment] = []
    var highlights: [Segment] = []

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        for highlight in highlights {
            highlight.color.withAlphaComponent(0.2).setFill()
            NSBezierPath(
                roundedRect: highlight.rect.insetBy(dx: -2, dy: -1),
                xRadius: 4,
                yRadius: 4
            ).fill()
        }
        for segment in segments {
            let line = NSRect(
                x: segment.rect.minX,
                y: segment.rect.minY - 3,
                width: max(6, segment.rect.width),
                height: 2
            )
            segment.color.withAlphaComponent(0.9).setFill()
            NSBezierPath(roundedRect: line, xRadius: 1, yRadius: 1).fill()
        }
    }
}
