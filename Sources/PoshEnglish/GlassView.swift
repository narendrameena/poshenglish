import AppKit

/// The background of the card and panels that float over other apps.
///
/// By default it is a solid light card with dark words, the same in light and
/// dark mode, so it reads plainly over anything. With the glass look chosen
/// it is frosted glass instead: the blurred backdrop, then an even wash, with
/// the contents above both so that words keep their own colours.
final class GlassView: NSView {
    private let material: NSVisualEffectView.Material
    private let wantsScrim: Bool
    private var effect: NSVisualEffectView?
    private var scrim: ScrimView?
    private var isOutlined = false

    var cornerRadius: CGFloat = 18 {
        didSet { roundCorners() }
    }

    /// - Parameter scrim: With the glass look, adds a soft wash over the blur
    ///   so text stays easy to read whatever happens to be behind it.
    init(material: NSVisualEffectView.Material = .hudWindow, scrim: Bool = false) {
        self.material = material
        wantsScrim = scrim
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        applyStyle()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(styleChanged),
            name: PoshTheme.popUpStyleChanged,
            object: nil
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// A fine edge: bright on glass, a soft grey on a light card.
    func outline() {
        isOutlined = true
        layer?.borderWidth = 1
        layer?.borderColor = (effect == nil
            ? NSColor.black.withAlphaComponent(0.14)
            : NSColor.white.withAlphaComponent(0.26)).cgColor
    }

    @objc private func styleChanged() {
        applyStyle()
    }

    private func applyStyle() {
        if PoshSettings.shared.glassPopUps {
            if effect == nil {
                let blur = NSVisualEffectView()
                blur.material = material
                blur.blendingMode = .behindWindow
                blur.state = .active
                blur.wantsLayer = true
                blur.layer?.masksToBounds = true
                blur.frame = bounds
                blur.autoresizingMask = [.width, .height]
                addSubview(blur, positioned: .below, relativeTo: nil)
                effect = blur
                if wantsScrim {
                    let tint = ScrimView()
                    tint.frame = bounds
                    tint.autoresizingMask = [.width, .height]
                    addSubview(tint, positioned: .above, relativeTo: blur)
                    scrim = tint
                }
            }
            appearance = nil
            layer?.backgroundColor = nil
        } else {
            effect?.removeFromSuperview()
            effect = nil
            scrim?.removeFromSuperview()
            scrim = nil
            // Dark words on a light card, whatever the Mac itself is set to.
            appearance = NSAppearance(named: .aqua)
            layer?.backgroundColor = NSColor.white.cgColor
        }
        roundCorners()
        if isOutlined {
            outline()
        }
        needsDisplay = true
    }

    private func roundCorners() {
        layer?.cornerRadius = cornerRadius
        effect?.layer?.cornerRadius = cornerRadius
    }
}

/// A translucent wash that follows light and dark mode.
final class ScrimView: NSView {
    init() {
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        // Strong enough that words stay easy to read over a busy window.
        layer?.backgroundColor = (dark
            ? NSColor.black.withAlphaComponent(0.6)
            : NSColor.white.withAlphaComponent(0.8)).cgColor
    }
}

final class LiquidBackgroundView: NSView {
    private let gradient = CAGradientLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        gradient.colors = [
            PoshTheme.lightPaper.cgColor,
            PoshTheme.lightPaper.blended(withFraction: 0.06, of: PoshTheme.accent)?.cgColor ?? PoshTheme.lightPaper.cgColor,
            PoshTheme.lightPaper.cgColor
        ]
        gradient.startPoint = CGPoint(x: 0, y: 1)
        gradient.endPoint = CGPoint(x: 1, y: 0)
        gradient.locations = [0, 0.38, 1]
        layer = gradient
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        gradient.frame = bounds
    }
}

@MainActor
func addGlassBorder(to view: NSView, cornerRadius: CGFloat = 14) {
    view.wantsLayer = true
    view.layer?.cornerRadius = cornerRadius
    (view as? GlassView)?.cornerRadius = cornerRadius
    view.layer?.borderWidth = 1
    view.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
    view.layer?.shadowColor = NSColor.black.withAlphaComponent(0.16).cgColor
    view.layer?.shadowOpacity = 1
    view.layer?.shadowRadius = 16
    view.layer?.shadowOffset = NSSize(width: 0, height: -8)
}
