import SwiftUI

// The app's design tokens: one spacing scale, one set of sizes, one set of corner radii.
//
// These are the project's own values, chosen to sit well beside the system's components; they
// are not measurements from Apple's guidelines. What does come from the guidelines: text uses
// the semantic text styles only (San Francisco through the system font, Dynamic Type), nothing
// is smaller than the system's minimum of 11 pt, weights are Regular to Bold, and everything
// that can be touched is at least 44 by 44 points.
//
// The home screen sets its two titles in the serif design (`.fontDesign(.serif)`). That is still
// the system font (New York) in a semantic text style, so it follows Dynamic Type like the rest.

enum HSSpacing {
    static let xxs: CGFloat = 4
    static let xs: CGFloat = 8
    static let s: CGFloat = 12
    static let m: CGFloat = 16
    static let l: CGFloat = 20
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
}

enum HSLayout {
    /// Leading and trailing edge of every screen's own content.
    static let margin: CGFloat = HSSpacing.l
    /// Smallest size of anything that can be touched.
    static let minimumHitTarget: CGFloat = 44
    /// Height of the label inside a large button; with the system's padding the button is 52 pt.
    static let buttonLabelHeight: CGFloat = 28
    /// The circle behind the current sound's icon, and the icon in it at the default text size.
    static let heroDiameter: CGFloat = 184
    static let heroSymbol: CGFloat = 76
    static let heroSymbolLimit: CGFloat = 112
    static let statusDot: CGFloat = 8
    /// Outer diameter of the match-strength arc: the disc, an 11 pt gap and the lit stroke on each side.
    static let heroRing: CGFloat = 216
    /// Lit and unlit segments differ in thickness as well as colour, so the level does not depend
    /// on telling two colours apart.
    static let heroArcLit: CGFloat = 5
    static let heroArcUnlit: CGFloat = 2
    /// Degrees. Three segments and two gaps span 270; the open quarter is at the bottom.
    static let heroArcSegment: Double = 82
    static let heroArcGap: Double = 12
    /// The halo behind the disc grows to this scale and back; one way takes `haloPeriod` seconds.
    /// At 1.06 it is 195 pt wide, inside the arc's inner edge (206 pt).
    static let haloScale: CGFloat = 1.06
    static let haloPeriod: Double = 3.6
}

enum HSRadius {
    static let card: CGFloat = 20
}

/// The home screen's palette: warm paper, warm ink and one clay accent, each with a light and a
/// dark value. Other screens keep the system colours and the asset catalog's accent.
///
/// Contrast against `paper`, calculated with the WCAG formula and not measured on a display:
/// `ink` 14.8 (light) / 14.6 (dark), `inkSecondary` 5.3 / 6.7, `accent` 4.8 / 6.9, `track` 3.5 / 4.0,
/// `high` 4.6 / 8.5, `urgent` 5.3 / 6.2. `hairline` is 1.3, so it never carries meaning.
enum HSColor {
    /// Screen background.
    static let paper = dynamic(light: (250, 247, 240), dark: (28, 26, 23))
    /// The hero disc and the quiet buttons.
    static let paperRaised = dynamic(light: (242, 237, 227), dark: (40, 37, 33))
    /// 1 pt borders only.
    static let hairline = dynamic(light: (224, 217, 205), dark: (62, 58, 52))
    /// Unlit arc segments, the hollow Off dot, unlit priority bars, the icon while not listening.
    static let track = dynamic(light: (140, 131, 118), dark: (128, 121, 110))
    static let ink = dynamic(light: (38, 34, 29), dark: (240, 235, 225))
    static let inkSecondary = dynamic(light: (110, 102, 92), dark: (168, 160, 148))
    /// Start button, lit arc, halo, the listening dot, links.
    static let accent = dynamic(light: (176, 82, 48), dark: (230, 140, 104))
    /// Text on `accent`.
    static let onAccent = dynamic(light: (255, 252, 247), dark: (28, 26, 23))
    /// High priority (icon, arc, bars) and the status dot of a problem state.
    static let high = dynamic(light: (178, 88, 0), dark: (255, 159, 64))
    static let urgent = dynamic(light: (196, 43, 43), dark: (255, 105, 97))
    /// The "Stop Listening" label.
    static let stop = dynamic(light: (178, 42, 32), dark: (255, 120, 105))

    private typealias RGB = (red: CGFloat, green: CGFloat, blue: CGFloat)

    /// Components are 0...255. Resolved from the trait collection, so no asset catalog entry is needed.
    private static func dynamic(light: RGB, dark: RGB) -> Color {
        // `@Sendable`: SwiftUI resolves colours on its render thread while something animates. A
        // closure that inherits this target's main-actor isolation traps there.
        Color(uiColor: UIColor { @Sendable traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: rgb.red / 255, green: rgb.green / 255, blue: rgb.blue / 255, alpha: 1)
        })
    }
}
