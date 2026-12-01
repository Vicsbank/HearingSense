import SwiftUI

// The app's design tokens: one spacing scale, one set of sizes, one set of corner radii.
//
// These are the project's own values, chosen to sit well beside the system's components; they
// are not measurements from Apple's guidelines. What does come from the guidelines: text uses
// the semantic text styles only (San Francisco through the system font, Dynamic Type), nothing
// is smaller than the system's minimum of 11 pt, weights are Regular to Bold, and everything
// that can be touched is at least 44 by 44 points.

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
    /// The disc behind the current sound's icon, and the icon in it at the default text size.
    static let heroDiameter: CGFloat = 92
    static let heroSymbol: CGFloat = 42
    static let heroSymbolLimit: CGFloat = 56
    static let statusDot: CGFloat = 8
    /// The wavefronts beside the disc: the band they are drawn in, the first arc's distance from
    /// the disc's centre, the distance between arcs, and their stroke.
    static let wavefrontHeight: CGFloat = 208
    static let wavefrontFirstRadius: CGFloat = 78
    static let wavefrontStep: CGFloat = 40
    static let wavefrontStroke: CGFloat = 11
    /// The circle behind a sound's icon in a list row.
    static let rowGlyph: CGFloat = 36
}

enum HSRadius {
    static let card: CGFloat = 20
    /// The listening panel on the first screen.
    static let panel: CGFloat = 36
}

// MARK: - Colour

// The app icon is a white source and its wavefronts on a deep teal that darkens downwards. The
// listening panel is that icon at full size, and its colour is the state: neutral while the
// microphone is off, the icon's teal while listening, amber and red for sounds that the
// attention engine ranks high or urgent. White text on each of the coloured fields has a
// contrast of at least 5.5 to 1 at the lighter end of the gradient. The state is always written
// out as well, so nothing depends on the colour.

extension Color {
    static let hsTideTop = Color(red: 0.055, green: 0.353, blue: 0.392)
    static let hsTideBottom = Color(red: 0.039, green: 0.188, blue: 0.267)
    static let hsCautionTop = Color(red: 0.667, green: 0.322, blue: 0.031)
    static let hsCautionBottom = Color(red: 0.522, green: 0.239, blue: 0.020)
    static let hsAlarmTop = Color(red: 0.761, green: 0.157, blue: 0.110)
    static let hsAlarmBottom = Color(red: 0.557, green: 0.090, blue: 0.063)
}

/// What the listening panel shows, as a colour field.
enum HSField: Hashable {
    case off, listening, caution, urgent

    var isColored: Bool { self != .off }

    var background: AnyShapeStyle {
        switch self {
        case .off: AnyShapeStyle(Color(.tertiarySystemFill))
        case .listening: Self.gradient(.hsTideTop, .hsTideBottom)
        case .caution: Self.gradient(.hsCautionTop, .hsCautionBottom)
        case .urgent: Self.gradient(.hsAlarmTop, .hsAlarmBottom)
        }
    }

    /// Text on the field.
    var ink: Color { isColored ? .white : .primary }
    var secondaryInk: Color { isColored ? .white.opacity(0.8) : .secondary }

    /// The disc the sound's icon sits on, and the icon.
    var disc: Color { isColored ? .white : Color(.systemFill) }
    var glyph: Color {
        switch self {
        case .off: Color(.secondaryLabel)
        case .listening: .hsTideBottom
        case .caution: .hsCautionBottom
        case .urgent: .hsAlarmBottom
        }
    }

    /// A wavefront: bright when the microphone level reaches it.
    func wavefront(isLit: Bool) -> Color {
        guard isColored else { return Color(.systemFill) }
        return .white.opacity(isLit ? 0.92 : 0.16)
    }

    private static func gradient(_ top: Color, _ bottom: Color) -> AnyShapeStyle {
        AnyShapeStyle(LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom))
    }
}

// MARK: - Type

extension Font {
    /// The display face, for the one thing a screen is about (the current sound, a summary's
    /// title): San Francisco at its expanded width, heavy. A text style, so it follows Dynamic Type.
    static func hsDisplay(_ style: Font.TextStyle) -> Font {
        .system(style, weight: .heavy).width(.expanded)
    }
}
