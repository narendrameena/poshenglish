import AppKit
import PoshEnglishCore

@MainActor
final class InlineSuggestionTextView: NSTextView {
    var suggestions: [WritingSuggestion] = []
    var onHover: ((WritingSuggestion?, NSPoint) -> Void)?
    /// Called when a rewrite is chosen from the right-click menu.
    var onRewrite: ((RewriteStyle) -> Void)?

    /// Ruled paper, for themes that have it: the colour of the rules and of
    /// the margin line, and the height of each line of writing.
    var ruleColor: NSColor? {
        didSet { needsDisplay = true }
    }
    var marginColor: NSColor?
    var lineStep: CGFloat = 0

    private var trackingArea: NSTrackingArea?
    private var hoveredSuggestionID: UUID?

    override func draw(_ dirtyRect: NSRect) {
        if let ruleColor, lineStep > 6 {
            let top = textContainerInset.height
            ruleColor.setFill()
            var line = max(1, Int(floor((dirtyRect.minY - top) / lineStep)))
            while true {
                let y = floor(top + CGFloat(line) * lineStep) - 5
                if y > dirtyRect.maxY { break }
                NSRect(x: dirtyRect.minX, y: y, width: dirtyRect.width, height: 1).fill()
                line += 1
            }
            if let marginColor {
                marginColor.setFill()
                NSRect(x: floor(textContainerInset.width) - 14, y: dirtyRect.minY, width: 1, height: dirtyRect.height).fill()
            }
        }
        super.draw(dirtyRect)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeInKeyWindow, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        guard let layoutManager, let textContainer else {
            onHover?(nil, NSEvent.mouseLocation)
            return
        }

        var point = convert(event.locationInWindow, from: nil)
        point.x -= textContainerOrigin.x
        point.y -= textContainerOrigin.y
        let glyphIndex = layoutManager.glyphIndex(
            for: point,
            in: textContainer,
            fractionOfDistanceThroughGlyph: nil
        )
        let characterIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
        // A marked word wins; otherwise the sentence it sits in, if that has a rewrite.
        let suggestion = suggestions.first {
            $0.kind != .sentence && NSLocationInRange(characterIndex, $0.range)
        } ?? suggestions.first {
            $0.kind == .sentence && NSLocationInRange(characterIndex, $0.range)
        }

        let suggestionID = suggestion?.id
        guard hoveredSuggestionID != suggestionID else { return }
        hoveredSuggestionID = suggestionID
        onHover?(suggestion, NSEvent.mouseLocation)
    }

    /// Right-click: rewrites for the selected words, or the sentence under the cursor.
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        guard onRewrite != nil, !string.isEmpty else { return menu }
        let titles: [(String, Int)] = [("Rephrase", 0), ("Shorten", 1), ("Friendlier", 2), ("More Formal", 3)]
        for (index, entry) in titles.enumerated() {
            let item = NSMenuItem(title: entry.0, action: #selector(rewriteChosen(_:)), keyEquivalent: "")
            item.tag = entry.1
            item.target = self
            menu.insertItem(item, at: index)
        }
        menu.insertItem(.separator(), at: titles.count)
        return menu
    }

    @objc private func rewriteChosen(_ sender: NSMenuItem) {
        let styles: [RewriteStyle] = [.rephrase, .shorten, .friendlier, .moreFormal]
        guard styles.indices.contains(sender.tag) else { return }
        onRewrite?(styles[sender.tag])
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        hoveredSuggestionID = nil
        onHover?(nil, NSEvent.mouseLocation)
    }

    /// Where a range of the draft sits on screen, so a card can open right under it.
    func screenRect(for range: NSRange) -> NSRect? {
        guard let layoutManager, let textContainer, let window,
              NSMaxRange(range) <= (string as NSString).length else {
            return nil
        }
        let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
        rect.origin.x += textContainerOrigin.x
        rect.origin.y += textContainerOrigin.y
        return window.convertToScreen(convert(rect, to: nil))
    }

    func mark(_ suggestions: [WritingSuggestion]) {
        self.suggestions = suggestions
        hoveredSuggestionID = nil
        guard let layoutManager else { return }

        let wholeText = NSRange(location: 0, length: textStorage?.length ?? 0)
        layoutManager.removeTemporaryAttribute(.underlineStyle, forCharacterRange: wholeText)
        layoutManager.removeTemporaryAttribute(.underlineColor, forCharacterRange: wholeText)

        // Sentences with a rewrite get a faint dotted line; marked words are drawn over it.
        let ordered = suggestions.filter { $0.kind == .sentence } + suggestions.filter { $0.kind != .sentence }
        for suggestion in ordered {
            guard suggestion.range.location != NSNotFound,
                  NSMaxRange(suggestion.range) <= wholeText.length else {
                continue
            }
            let isSentence = suggestion.kind == .sentence
            let color = isSentence
                ? PoshTheme.courtesy.withAlphaComponent(0.55)
                : PoshTheme.color(for: suggestion.category)
            let style = isSentence
                ? NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue
                : NSUnderlineStyle.thick.rawValue
            layoutManager.addTemporaryAttribute(
                .underlineStyle,
                value: style,
                forCharacterRange: suggestion.range
            )
            layoutManager.addTemporaryAttribute(
                .underlineColor,
                value: color,
                forCharacterRange: suggestion.range
            )
        }
        needsDisplay = true
    }
}
