import SwiftUI

// The app's design tokens: one spacing scale, one set of sizes, one set of corner radii.
//
// These are the project's own values, chosen to sit well beside the system's components; they
// are not measurements from Apple's guidelines. What does come from the guidelines: text uses
// the semantic text styles only (San Francisco through the system font, Dynamic Type), nothing
// is smaller than the system's minimum of 11 pt, weights are Regular to Bold, and everything
// that can be touched is at least 44 by 44 points.
//
// Titles are set in the serif design (`.fontDesign(.serif)`, `hsDisplayFont`, and `HSChrome` for the
// navigation bar). That is still the system font (New York) in a semantic text style, so it follows
// Dynamic Type like the rest. Body text stays San Francisco.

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

/// The app's palette: warm paper, warm ink and one clay accent, each with a light and a dark value.
/// Every screen uses it (`hsAppTheme`, `HSForm`, `HSList`, `hsScreen`); the asset catalog's
/// AccentColor holds the same clay for what the system draws by itself.
///
/// Contrast, calculated with the WCAG formula and not measured on a display, light / dark:
///
/// | colour         | on `paper`  | on `paperRaised` |
/// |----------------|-------------|------------------|
/// | `ink`          | 14.8 / 14.6 | 13.5 / 12.8      |
/// | `inkSecondary` | 5.3 / 6.7   | 4.8 / 5.9        |
/// | `track`        | 3.5 / 4.0   | 3.2 / 3.5        |
/// | `accent`       | 4.8 / 6.9   | 4.4 / 6.0        |
/// | `accentText`   | 5.3 / 6.9   | 4.9 / 6.0        |
/// | `high`         | 4.6 / 8.5   | 4.2 / 7.5        |
/// | `caution`      | 5.5 / 8.5   | 5.1 / 7.5        |
/// | `positive`     | 5.3 / 8.7   | 4.9 / 7.7        |
/// | `urgent`       | 5.3 / 6.2   | 4.8 / 5.4        |
/// | `stop`         | 6.1 / 6.7   | 5.6 / 5.9        |
///
/// `onAccent` on `accent` is 5.0 / 6.9, on `high` 4.8 / 8.5, on `urgent` 5.5 / 6.2. `hairline` is
/// 1.3 on `paper`, so it never carries meaning. Text of body size uses the colours that reach 4.5
/// on both surfaces; `track`, `accent` and `high` on raised paper are for graphics and large text.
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
    /// The tint of every screen: links, plain buttons, switches, progress bars. A shade deeper than
    /// `accent` in light, where `accent` as body text on raised paper would be 4.4:1.
    static let accentText = dynamic(light: (166, 76, 44), dark: (230, 140, 104))
    /// Text on `accent`, and on a `high` or `urgent` fill.
    static let onAccent = dynamic(light: (255, 252, 247), dark: (28, 26, 23))
    /// High priority (icon, arc, bars) and the status dot of a problem state.
    static let high = dynamic(light: (178, 88, 0), dark: (255, 159, 64))
    static let urgent = dynamic(light: (196, 43, 43), dark: (255, 105, 97))
    /// The "Stop Listening" label and destructive actions.
    static let stop = dynamic(light: (178, 42, 32), dark: (255, 120, 105))
    /// A warning in words (something is off, missing or failed but not dangerous). `high` deepened
    /// for body text on raised paper; always beside an icon or wording that says the same.
    static let caution = dynamic(light: (158, 78, 0), dark: (255, 159, 64))
    /// Success in words ("Downloaded and verified"), with a checkmark.
    static let positive = dynamic(light: (44, 116, 62), dark: (126, 201, 132))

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

// MARK: - Theme

/// The parts of the look that SwiftUI has no modifier for. Installed once, before the first window.
@MainActor
enum HSChrome {
    static func install() {
        let ink = UIColor(HSColor.ink)
        let navigationBar = UINavigationBar.appearance()
        // Screen titles in the serif design of the home screen's titles (New York, the system's own
        // serif). The large title keeps its text style, so it follows the text size, also when that
        // changes while the app runs (seen in the Simulator); the inline title has a fixed size, as
        // the system's has.
        navigationBar.largeTitleTextAttributes = [
            .font: serif(UIFontDescriptor.preferredFontDescriptor(withTextStyle: .largeTitle), weight: .medium),
            .foregroundColor: ink,
        ]
        navigationBar.titleTextAttributes = [
            .font: serif(UIFont.systemFont(ofSize: 17).fontDescriptor, weight: .semibold),
            .foregroundColor: ink,
        ]
        // The tab bar needs nothing here: its selected item takes the tint, and the glass bar draws
        // the other items in the system's label colour whatever `UITabBarAppearance`,
        // `unselectedItemTintColor` or a styled tab label say (tried on iOS 27.2).
    }

    private static func serif(_ descriptor: UIFontDescriptor, weight: UIFont.Weight) -> UIFont {
        let design = descriptor.withDesign(.serif) ?? descriptor
        let weighted = design.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]])
        // Size 0 keeps the descriptor's own size.
        return UIFont(descriptor: weighted, size: 0)
    }
}

extension View {
    /// The whole app, applied once at the root: the clay tint. The text colours are set per screen
    /// (`hsScreen`), because at the root they would also recolour the tab bar's icons.
    func hsAppTheme() -> some View {
        tint(HSColor.accentText)
    }

    /// One screen: paper behind it, under the bars as well, and warm ink for the three text levels
    /// (the default text colour, and what the system's own secondary and tertiary parts resolve to).
    /// `HSForm` and `HSList` include it; a screen built on a `ScrollView` or a placeholder applies
    /// it itself.
    ///
    /// The app's own secondary text names `HSColor.inkSecondary`: `.foregroundStyle(.secondary)` on
    /// a `Text` resolves to half-transparent ink (3.2:1 on paper), not to the second level set here.
    func hsScreen() -> some View {
        hsInk().background(HSColor.paper.ignoresSafeArea())
    }

    /// The text colours of `hsScreen` alone, for what lies on a screen that has its paper already
    /// (an overlay on a list).
    func hsInk() -> some View {
        foregroundStyle(HSColor.ink, HSColor.inkSecondary, HSColor.track)
    }

    /// A title inside a screen, in the serif design of the home screen's titles.
    func hsDisplayFont(_ font: Font) -> some View {
        self.font(font.weight(.medium)).fontDesign(.serif)
    }

    /// Rows of a form or list: raised paper, with a separator that is visible on it, and the text
    /// colours of `hsScreen` (which also reach the section headers).
    fileprivate func hsRows() -> some View {
        hsInk()
            .buttonStyle(HSTextButtonStyle(fillsRow: true))
            .labeledContentStyle(HSValueStyle())
            .listRowBackground(HSColor.paperRaised)
            .listRowSeparatorTint(HSColor.track.opacity(0.4))
    }

    /// The explanation under a form section. A section passes the rows' ink on to its footer, so
    /// the footer says that it is secondary itself.
    func hsFooter() -> some View {
        foregroundStyle(HSColor.inkSecondary)
    }
}

/// A button that is words in the tint, or in the stop colour when it is destructive. The system's
/// own plain buttons take the text colour of `hsScreen` and would look like ordinary text.
struct HSTextButtonStyle: ButtonStyle {
    /// In a form row: the whole width of the row can be touched, as with the system's row button.
    var fillsRow = false

    func makeBody(configuration: Configuration) -> some View {
        Words(fillsRow: fillsRow, configuration: configuration)
    }

    /// `isEnabled` is read here because the environment of a `ButtonStyle` itself is not the button's.
    private struct Words: View {
        var fillsRow: Bool
        var configuration: Configuration

        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .foregroundStyle(color)
                .frame(maxWidth: fillsRow ? .infinity : nil, alignment: .leading)
                .contentShape(Rectangle())
                .opacity(configuration.isPressed ? 0.5 : 1)
        }

        private var color: AnyShapeStyle {
            if !isEnabled { return AnyShapeStyle(HSColor.track) }
            return configuration.role == .destructive ? AnyShapeStyle(HSColor.stop) : AnyShapeStyle(.tint)
        }
    }
}

/// "Version  2.0.0": the value in the secondary ink, as the system shows it. With the text colours
/// of `hsScreen` the system's own style would draw it as dark as the label.
private struct HSValueStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        LabeledContent {
            configuration.content.foregroundStyle(HSColor.inkSecondary)
        } label: {
            configuration.label
        }
        // The system's layout; without this the style would call itself.
        .labeledContentStyle(.automatic)
    }
}

/// A `Form` on paper with raised-paper rows. Use it in place of `Form` on every screen.
struct HSForm<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Form { content.hsRows() }
            .scrollContentBackground(.hidden)
            .background(HSColor.paper.ignoresSafeArea())
    }
}

/// A `List` on paper with raised-paper rows. Use it in place of `List` on every screen.
struct HSList<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        List { content.hsRows() }
            .scrollContentBackground(.hidden)
            .background(HSColor.paper.ignoresSafeArea())
    }
}
