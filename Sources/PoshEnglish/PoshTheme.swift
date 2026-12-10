import AppKit
import PoshEnglishCore

/// One look for the window: its paper, ink, colours and typeface.
struct WindowTheme: Sendable {
    enum Mode: Sendable {
        /// Follows the Mac's light or dark appearance.
        case auto
        case light
        case dark
    }

    let id: String
    let name: String
    let mode: Mode
    let paper: NSColor
    let sidebar: NSColor
    let ink: NSColor
    /// The Draft tab's colour: the score ring, the main button, highlights.
    let accent: NSColor
    /// The Rewrite tab's colour.
    let second: NSColor
    /// The accent in a strength that reads as text on the paper.
    let accentText: NSColor
    let bubble: NSColor
    let field: NSColor
    /// Nil for the system serif (New York); "system" for San Francisco.
    var fontName: String?
    var fontScale: CGFloat = 1
    /// Ruled lines across the page and a margin line, for themes that have them.
    var rule: NSColor?
    var margin: NSColor?

    var appearance: NSAppearance? {
        switch mode {
        case .auto: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    func font(_ size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        let scaled = size * fontScale
        if fontName == "system" {
            return .systemFont(ofSize: scaled, weight: weight)
        }
        if let fontName, let font = NSFont(name: fontName, size: scaled) {
            return font
        }
        return PoshTheme.serif(scaled, weight: weight)
    }

    private static func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    /// The collection, in the order the gallery shows it.
    static let all: [WindowTheme] = [
        WindowTheme(
            id: "seaGlass", name: "Sea Glass", mode: .auto,
            paper: PoshTheme.dynamic(light: (0.965, 0.973, 0.969), dark: (0.082, 0.110, 0.102)),
            sidebar: PoshTheme.dynamic(light: (0.914, 0.937, 0.925), dark: (0.063, 0.086, 0.078)),
            ink: PoshTheme.dynamic(light: (0.106, 0.165, 0.149), dark: (0.902, 0.937, 0.925)),
            accent: rgb(0.247, 0.612, 0.541),
            second: rgb(0.420, 0.498, 0.878),
            accentText: PoshTheme.dynamic(light: (0.122, 0.478, 0.408), dark: (0.624, 0.890, 0.812)),
            bubble: PoshTheme.dynamic(light: (0.851, 0.925, 0.898), dark: (0.141, 0.220, 0.200)),
            field: PoshTheme.dynamic(light: (1, 1, 1), dark: (0.118, 0.153, 0.141))
        ),
        WindowTheme(
            id: "diary", name: "Diary", mode: .light,
            paper: rgb(0.992, 0.969, 0.914),
            sidebar: rgb(0.961, 0.925, 0.847),
            ink: rgb(0.118, 0.161, 0.329),
            accent: rgb(0.706, 0.357, 0.286),
            second: rgb(0.290, 0.435, 0.647),
            accentText: rgb(0.604, 0.286, 0.224),
            bubble: rgb(0.953, 0.898, 0.804),
            field: rgb(1, 0.988, 0.957),
            fontName: "Noteworthy-Light",
            rule: rgb(0.553, 0.682, 0.827, 0.5),
            margin: rgb(0.867, 0.494, 0.478, 0.55)
        ),
        WindowTheme(
            id: "parchment", name: "Parchment", mode: .light,
            paper: rgb(0.957, 0.925, 0.847),
            sidebar: rgb(0.918, 0.875, 0.776),
            ink: rgb(0.243, 0.180, 0.110),
            accent: rgb(0.612, 0.435, 0.220),
            second: rgb(0.565, 0.329, 0.290),
            accentText: rgb(0.478, 0.329, 0.149),
            bubble: rgb(0.906, 0.855, 0.745),
            field: rgb(0.980, 0.957, 0.898)
        ),
        WindowTheme(
            id: "midnight", name: "Midnight", mode: .dark,
            paper: rgb(0.059, 0.078, 0.137),
            sidebar: rgb(0.043, 0.059, 0.110),
            ink: rgb(0.863, 0.890, 0.953),
            accent: rgb(0.431, 0.592, 0.969),
            second: rgb(0.659, 0.510, 0.969),
            accentText: rgb(0.620, 0.737, 0.984),
            bubble: rgb(0.118, 0.161, 0.275),
            field: rgb(0.090, 0.118, 0.200)
        ),
        WindowTheme(
            id: "rose", name: "Rose Garden", mode: .light,
            paper: rgb(0.996, 0.961, 0.965),
            sidebar: rgb(0.976, 0.910, 0.922),
            ink: rgb(0.251, 0.137, 0.169),
            accent: rgb(0.835, 0.412, 0.510),
            second: rgb(0.647, 0.455, 0.800),
            accentText: rgb(0.690, 0.275, 0.380),
            bubble: rgb(0.973, 0.878, 0.898),
            field: rgb(1, 1, 1)
        ),
        WindowTheme(
            id: "lavender", name: "Lavender", mode: .light,
            paper: rgb(0.969, 0.961, 0.992),
            sidebar: rgb(0.925, 0.910, 0.976),
            ink: rgb(0.169, 0.149, 0.286),
            accent: rgb(0.557, 0.447, 0.855),
            second: rgb(0.310, 0.580, 0.780),
            accentText: rgb(0.420, 0.318, 0.722),
            bubble: rgb(0.898, 0.878, 0.969),
            field: rgb(1, 1, 1)
        ),
        WindowTheme(
            id: "typewriter", name: "Typewriter", mode: .light,
            paper: rgb(0.973, 0.969, 0.957),
            sidebar: rgb(0.929, 0.925, 0.906),
            ink: rgb(0.110, 0.110, 0.118),
            accent: rgb(0.310, 0.310, 0.325),
            second: rgb(0.698, 0.255, 0.224),
            accentText: rgb(0.243, 0.243, 0.259),
            bubble: rgb(0.902, 0.898, 0.878),
            field: rgb(1, 1, 1),
            fontName: "AmericanTypewriter",
            fontScale: 0.96
        ),
        WindowTheme(
            id: "forest", name: "Forest", mode: .dark,
            paper: rgb(0.071, 0.110, 0.086),
            sidebar: rgb(0.051, 0.082, 0.063),
            ink: rgb(0.890, 0.929, 0.890),
            accent: rgb(0.306, 0.584, 0.369),
            second: rgb(0.800, 0.635, 0.310),
            accentText: rgb(0.620, 0.855, 0.659),
            bubble: rgb(0.118, 0.188, 0.149),
            field: rgb(0.094, 0.141, 0.114)
        ),
        WindowTheme(
            id: "graphite", name: "Graphite", mode: .dark,
            paper: rgb(0.110, 0.110, 0.118),
            sidebar: rgb(0.086, 0.086, 0.094),
            ink: rgb(0.922, 0.922, 0.941),
            accent: rgb(0.455, 0.475, 0.525),
            second: rgb(0.345, 0.522, 0.729),
            accentText: rgb(0.800, 0.808, 0.835),
            bubble: rgb(0.173, 0.173, 0.184),
            field: rgb(0.141, 0.141, 0.149),
            fontName: "system"
        )
    ]
}

enum PoshTheme {
    // Fixed colours for the bar, cards and panels that appear in other apps.
    static let lightPaper = NSColor(srgbRed: 0.965, green: 0.973, blue: 0.969, alpha: 1)
    static let lightSidebar = NSColor(srgbRed: 0.914, green: 0.937, blue: 0.925, alpha: 1)
    static let lightInk = NSColor(srgbRed: 0.106, green: 0.165, blue: 0.149, alpha: 1)

    static let faint = NSColor.secondaryLabelColor
    static let hairline = NSColor.separatorColor.withAlphaComponent(0.5)
    static let sage = NSColor(srgbRed: 0.24, green: 0.50, blue: 0.38, alpha: 1)
    static let columnWidth: CGFloat = 660

    // Sea glass.
    static let seaGlass = NSColor(srgbRed: 0.247, green: 0.612, blue: 0.541, alpha: 1)
    static let seaGlassTint = NSColor(srgbRed: 0.776, green: 0.933, blue: 0.878, alpha: 1)
    static let seaGlassDeep = NSColor(srgbRed: 0.122, green: 0.478, blue: 0.408, alpha: 1)
    static let glyph = dynamic(light: (0.122, 0.478, 0.408), dark: (0.624, 0.890, 0.812))
    static let amber = NSColor(srgbRed: 0.949, green: 0.753, blue: 0.471, alpha: 1)
    static let amberInk = NSColor(srgbRed: 0.247, green: 0.153, blue: 0.016, alpha: 1)
    static let mint = NSColor(srgbRed: 0.749, green: 0.922, blue: 0.851, alpha: 1)
    static let mintInk = NSColor(srgbRed: 0.090, green: 0.384, blue: 0.310, alpha: 1)

    // One soft colour for each suggestion category, the same in every theme.
    static let correctness = dynamic(light: (0.851, 0.396, 0.357), dark: (0.941, 0.541, 0.502))
    static let clarity = dynamic(light: (0.310, 0.525, 0.910), dark: (0.498, 0.663, 0.961))
    static let poshness = dynamic(light: (0.557, 0.447, 0.855), dark: (0.647, 0.549, 0.941))
    static let courtesy = dynamic(light: (0.180, 0.620, 0.525), dark: (0.310, 0.749, 0.651))

    // List rows: a sliver of white over whatever is behind.
    static let rowFill = NSColor(name: nil) { appearance in
        isDark(appearance) ? NSColor(white: 1, alpha: 0.07) : NSColor(white: 1, alpha: 0.72)
    }
    static let rowBorder = NSColor(name: nil) { appearance in
        isDark(appearance) ? NSColor(white: 1, alpha: 0.1) : NSColor(white: 0, alpha: 0.07)
    }

    // MARK: - The window's theme

    /// Posted after the theme changes, so open windows can redraw.
    static let themeChanged = Notification.Name("PoshEnglishThemeChanged")
    /// Posted when the bar, cards and panel change between light cards and glass.
    static let popUpStyleChanged = Notification.Name("PoshEnglishPopUpStyleChanged")

    /// The look of the window. Chosen in the theme gallery and remembered.
    @MainActor static var theme: WindowTheme = {
        let saved = UserDefaults.standard.string(forKey: "theme")
        return WindowTheme.all.first { $0.id == saved } ?? WindowTheme.all[0]
    }()

    @MainActor
    static func select(_ chosen: WindowTheme, remember: Bool = true) {
        theme = chosen
        if remember {
            UserDefaults.standard.set(chosen.id, forKey: "theme")
        }
        NotificationCenter.default.post(name: themeChanged, object: nil)
    }

    @MainActor static var paper: NSColor { theme.paper }
    @MainActor static var sidebar: NSColor { theme.sidebar }
    @MainActor static var ink: NSColor { theme.ink }
    @MainActor static var accent: NSColor { theme.accent }
    @MainActor static var second: NSColor { theme.second }
    @MainActor static var accentText: NSColor { theme.accentText }
    @MainActor static var bubble: NSColor { theme.bubble }
    @MainActor static var field: NSColor { theme.field }

    /// The page you write on.
    @MainActor static var editorFont: NSFont { theme.font(18) }
    /// Rewritten text, set for reading.
    @MainActor static var readingFont: NSFont { theme.font(16) }
    /// Headings in the theme's own typeface.
    @MainActor static func titleFont(_ size: CGFloat) -> NSFont {
        theme.font(size, weight: .medium)
    }

    /// The system serif (New York): easy on the eye and a touch bookish.
    static func serif(_ size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        if let serif = base.fontDescriptor.withDesign(.serif),
           let font = NSFont(descriptor: serif, size: size) {
            return font
        }
        return NSFont(name: "Charter", size: size) ?? base
    }

    static func color(for category: WritingSuggestion.Category) -> NSColor {
        switch category {
        case .correctness: correctness
        case .clarity: clarity
        case .poshness: poshness
        case .courtesy: courtesy
        }
    }

    private static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    static func dynamic(
        light: (CGFloat, CGFloat, CGFloat),
        dark: (CGFloat, CGFloat, CGFloat)
    ) -> NSColor {
        NSColor(name: nil) { appearance in
            let tone = isDark(appearance) ? dark : light
            return NSColor(srgbRed: tone.0, green: tone.1, blue: tone.2, alpha: 1)
        }
    }
}
