import AppKit

@MainActor
final class ClarityOrbView: NSView {
    var score = 100 {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let bounds = self.bounds.insetBy(dx: 5, dy: 5)
        let track = NSBezierPath(ovalIn: bounds)
        NSColor.separatorColor.withAlphaComponent(0.2).setStroke()
        track.lineWidth = max(4, bounds.width * 0.09)
        track.stroke()

        let progress = CGFloat(max(0, min(100, score))) / 100
        let ring = NSBezierPath()
        ring.appendArc(
            withCenter: NSPoint(x: bounds.midX, y: bounds.midY),
            radius: bounds.width / 2,
            startAngle: 90,
            endAngle: 90 + 360 * progress,
            clockwise: false
        )
        PoshTheme.accent.setStroke()
        ring.lineWidth = max(4, bounds.width * 0.09)
        ring.lineCapStyle = .round
        ring.stroke()

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: max(13, bounds.width * 0.32), weight: .semibold),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph
        ]
        let text = "\(score)"
        let size = text.size(withAttributes: attributes)
        text.draw(
            at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2 - 1),
            withAttributes: attributes
        )
    }
}
