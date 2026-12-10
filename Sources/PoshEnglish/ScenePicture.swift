import AppKit

/// Development aid: one picture of everything PoshEnglish has on screen,
/// put together from its windows' own drawing, back to front. A picture of
/// the screen itself would need Screen Recording permission, which
/// PoshEnglish never asks for.
@MainActor
enum ScenePicture {
    /// Saves the picture as `<name>.png` in the development folder. Does
    /// nothing in an installed copy, which has no such folder.
    /// - Parameter name: Small letters, digits and hyphens only.
    static func save(named name: String, margin: CGFloat = 18) {
        guard let folder = PoshRuntime.developmentFolder,
              !name.isEmpty, name.count <= 40,
              name.allSatisfy({ ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "-" }) else { return }
        let url = folder.appendingPathComponent(name + ".png")
        // On whichever desktop they are: the preview may open on another one.
        let numbers = (NSWindow.windowNumbers(options: [.allSpaces]) ?? []).reversed()
        let windows = numbers
            .compactMap { NSApp.window(withWindowNumber: $0.intValue) }
            .filter { $0.isVisible && $0.alphaValue > 0 && $0.contentView != nil }
        guard var area = windows.first?.frame else { return }
        for window in windows.dropFirst() {
            area = area.union(window.frame)
        }
        area = area.insetBy(dx: -margin, dy: -margin).integral
        let scale: CGFloat = 2
        guard area.width <= 3_000, area.height <= 3_000,
              let canvas = NSBitmapImageRep(
                  bitmapDataPlanes: nil,
                  pixelsWide: Int(area.width * scale),
                  pixelsHigh: Int(area.height * scale),
                  bitsPerSample: 8,
                  samplesPerPixel: 4,
                  hasAlpha: true,
                  isPlanar: false,
                  colorSpaceName: .deviceRGB,
                  bytesPerRow: 0,
                  bitsPerPixel: 0
              ) else { return }
        canvas.size = area.size
        guard let context = NSGraphicsContext(bitmapImageRep: canvas) else { return }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        // A plain backdrop, the grey of an ordinary window.
        NSColor(srgbRed: 0.925, green: 0.93, blue: 0.94, alpha: 1).setFill()
        NSRect(origin: .zero, size: area.size).fill()
        for window in windows {
            guard let view = window.contentView,
                  let piece = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: piece)
            let place = NSRect(
                x: window.frame.minX - area.minX,
                y: window.frame.minY - area.minY,
                width: window.frame.width,
                height: window.frame.height
            )
            NSGraphicsContext.saveGraphicsState()
            if window.hasShadow {
                // In place of the window's own shadow, one cast by its shape.
                let shadow = NSShadow()
                shadow.shadowColor = NSColor.black.withAlphaComponent(0.2)
                shadow.shadowBlurRadius = 14
                shadow.shadowOffset = NSSize(width: 0, height: -5)
                shadow.set()
            }
            piece.draw(in: place, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
        }
        NSGraphicsContext.restoreGraphicsState()

        if let data = canvas.representation(using: .png, properties: [:]) {
            try? data.write(to: url)
        }
    }
}
