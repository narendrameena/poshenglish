import AppKit

/// The PoshEnglish mark: a single-stroke "P" resting on a soft underline.
enum PoshGlyph {
    /// Strokes the mark into `rect`. Expects an unflipped (y-up) drawing context.
    static func stroke(in rect: NSRect, color: NSColor) {
        let scale = min(rect.width, rect.height) / 24
        func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
            NSPoint(x: rect.minX + x * scale, y: rect.minY + (24 - y) * scale)
        }

        color.setStroke()

        let letter = NSBezierPath()
        letter.move(to: point(8.5, 17.5))
        letter.line(to: point(8.5, 5.5))
        letter.line(to: point(13.5, 5.5))
        letter.appendArc(
            withCenter: point(13.5, 9.8),
            radius: 4.3 * scale,
            startAngle: 90,
            endAngle: -90,
            clockwise: true
        )
        letter.line(to: point(8.5, 14.1))
        letter.lineWidth = 2.6 * scale
        letter.lineCapStyle = .round
        letter.lineJoinStyle = .round
        letter.stroke()

        let underline = NSBezierPath()
        underline.move(to: point(6.5, 21))
        underline.curve(
            to: point(17.5, 21),
            controlPoint1: point(10, 22.6),
            controlPoint2: point(14, 22.6)
        )
        underline.lineWidth = 1.6 * scale
        underline.lineCapStyle = .round
        underline.stroke()
    }

    /// The letter by itself, as tall as `rect`, for signs too small to carry
    /// the underline as well. Expects an unflipped (y-up) drawing context.
    static func letter(in rect: NSRect, color: NSColor) {
        // The P of `stroke`: 9.3 wide and 12 tall along the middle of its
        // line, drawn with a slightly heavier pen so that it reads when small.
        let pen: CGFloat = 2.9
        let scale = min(rect.width / (9.3 + pen), rect.height / (12 + pen))
        let left = rect.midX - 9.3 * scale / 2
        let top = rect.midY + 12 * scale / 2
        func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
            NSPoint(x: left + (x - 8.5) * scale, y: top - (y - 5.5) * scale)
        }

        color.setStroke()
        let letter = NSBezierPath()
        letter.move(to: point(8.5, 17.5))
        letter.line(to: point(8.5, 5.5))
        letter.line(to: point(13.5, 5.5))
        letter.appendArc(
            withCenter: point(13.5, 9.8),
            radius: 4.3 * scale,
            startAngle: 90,
            endAngle: -90,
            clockwise: true
        )
        letter.line(to: point(8.5, 14.1))
        letter.lineWidth = pen * scale
        letter.lineCapStyle = .round
        letter.lineJoinStyle = .round
        letter.stroke()
    }

    /// A template image for the menu bar, so macOS tints it for light and dark bars.
    static func menuBarImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            PoshGlyph.stroke(in: rect, color: .black)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "PoshEnglish"
        return image
    }
}
