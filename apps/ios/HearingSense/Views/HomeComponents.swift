import HearingSenseDomain
import IslandViews
import SwiftUI

// The parts of the home screen: the focal mark with its match-strength arc and halo, the priority
// chip, and the capsule buttons (which the other screens use too). All of them use `HSColor`.

enum HomeMotion {
    /// How the mark changes from one sound or level to the next: a short spring, or a 0.2 s
    /// cross-fade with Reduce Motion.
    static func change(reduceMotion: Bool) -> Animation {
        reduceMotion ? Animation.easeInOut(duration: 0.2) : Animation.snappy(duration: 0.35)
    }
}

// MARK: - Match strength

/// The match strength of the sound shown, as three segments around the hero disc: one, two or
/// three are lit. An ordinal level from an uncalibrated score, so it is never drawn as a gauge
/// with a continuous fill. Draws nothing when there is no level.
struct HomeMatchArc: View {
    var strength: MatchStrength?
    var tint: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let lit = strength?.level ?? 0
        let step = (HSLayout.heroArcSegment + HSLayout.heroArcGap) / 360
        let length = HSLayout.heroArcSegment / 360
        ZStack {
            ForEach(0..<3, id: \.self) { index in
                let isLit = index < lit
                // Both widths are stroked on the lit stroke's centreline, so a segment thickens in place.
                Circle()
                    .inset(by: HSLayout.heroArcLit / 2)
                    .trim(from: Double(index) * step, to: Double(index) * step + length)
                    .stroke(isLit ? tint : HSColor.track,
                            style: StrokeStyle(lineWidth: isLit ? HSLayout.heroArcLit : HSLayout.heroArcUnlit, lineCap: .round))
            }
        }
        // A circle's path starts at 3 o'clock; 135° puts the open quarter at the bottom.
        .rotationEffect(.degrees(135))
        .frame(width: HSLayout.heroRing, height: HSLayout.heroRing)
        .opacity(strength == nil ? 0 : 1)
        .animation(HomeMotion.change(reduceMotion: reduceMotion), value: strength)
        .accessibilityHidden(true)
    }
}

/// A slow breath behind the disc while the app listens. A liveness cue only: it is not driven by
/// the microphone level. With Reduce Motion it is a still rim.
struct HomeHalo: View {
    var isActive: Bool
    var tint: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let scale = HSLayout.haloScale
        let period = HSLayout.haloPeriod
        let circle = Circle()
            .fill(tint.opacity(0.10))
            .frame(width: HSLayout.heroDiameter, height: HSLayout.heroDiameter)
        Group {
            if !isActive {
                circle.hidden()
            } else if reduceMotion {
                circle.scaleEffect((1 + scale) / 2)
            } else {
                // The animator is in the tree only while listening, so nothing repeats when off.
                circle.phaseAnimator([false, true]) { view, isExpanded in
                    view.scaleEffect(isExpanded ? scale : 1)
                } animation: { _ in
                    .easeInOut(duration: period)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// The one focal mark: the current sound's icon on a disc, the halo behind it and the
/// match-strength arc around it. Decorative for VoiceOver; the words beside it say the same.
struct HomeHeroMark: View {
    var symbol: String
    /// The app's six-bar glyph in place of a symbol: listening, nothing recognized.
    var usesBrandMark: Bool
    /// False while off or paused: grey icon, no halo. Off must not depend on colour alone, so the
    /// glyph differs as well.
    var isOn: Bool
    var tint: Color
    var strength: MatchStrength?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var symbolSize = HSLayout.heroSymbol

    var body: some View {
        ZStack {
            HomeHalo(isActive: isOn, tint: tint)
            Circle()
                .fill(HSColor.paperRaised)
                .overlay { Circle().strokeBorder(HSColor.hairline, lineWidth: 1) }
                .frame(width: HSLayout.heroDiameter, height: HSLayout.heroDiameter)
            icon
                .font(.system(size: min(symbolSize, HSLayout.heroSymbolLimit), weight: .medium))
                .foregroundStyle(isOn ? tint : HSColor.track)
                .animation(HomeMotion.change(reduceMotion: reduceMotion), value: symbol)
                .animation(HomeMotion.change(reduceMotion: reduceMotion), value: usesBrandMark)
            HomeMatchArc(strength: isOn ? strength : nil, tint: tint)
        }
        .frame(width: HSLayout.heroRing, height: HSLayout.heroRing)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var icon: some View {
        if usesBrandMark {
            IslandBrandMark()
                .transition(.opacity)
        } else {
            SoundSymbolImage(symbol)
                .symbolRenderingMode(.hierarchical)
                .contentTransition(reduceMotion ? ContentTransition.opacity : ContentTransition.symbolEffect(.replace))
                .transition(.opacity)
        }
    }
}

// MARK: - Priority

/// Priority as a level that does not depend on colour: three rising bars, two lit for high and
/// three for urgent. The home screen's counterpart of `IslandPriorityMark`.
struct HomePriorityBars: View {
    var level: Int
    var tint: Color

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<3, id: \.self) { index in
                Capsule()
                    .fill(index < level ? tint : HSColor.track.opacity(0.55))
                    .frame(width: 3, height: 5 + 3 * CGFloat(index))
            }
        }
        .accessibilityHidden(true)
    }
}

/// "High priority" or "Urgent" above the title. Draws nothing for lower priorities, which the
/// home screen does not single out.
struct HomePriorityChip: View {
    var priority: AttentionPriority

    var body: some View {
        if priority >= .high {
            let isUrgent = priority == .urgent
            let tint = isUrgent ? HSColor.urgent : HSColor.high
            HStack(spacing: HSSpacing.xs - 2) {
                HomePriorityBars(level: isUrgent ? 3 : 2, tint: tint)
                // The words are in ink: on the tinted capsule the tint itself would be too faint.
                Text(isUrgent ? "Urgent" : "High priority")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(HSColor.ink)
            }
            .padding(.horizontal, HSSpacing.s)
            .padding(.vertical, HSSpacing.xxs + 1)
            .background(tint.opacity(0.14), in: Capsule())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isUrgent ? "Urgent priority" : "High priority")
        }
    }
}

// MARK: - Buttons

/// The app's capsule buttons, 52 pt high at the default text size: the label's 28 pt minimum plus
/// 12 pt above and below. The label decides its own width, so that the two buttons of the home
/// screen's listening state can sit side by side or stack.
///
/// Used in place of the system's prominent and bordered styles: those draw white text on the tint
/// (2.5:1 on the dark clay) and tinted text on a tinted fill (under 4:1).
struct HSPillButtonStyle: ButtonStyle {
    enum Kind {
        /// The filled button: the screen's main action.
        case primary
        /// Raised paper with a hairline border.
        case quiet
        /// Quiet, with the label in the stop colour.
        case stop
    }

    /// What the button lies on. A quiet button is filled with the other of the two papers, so that
    /// it stays a shape on a card or a form row.
    enum Surface {
        case paper, raised
    }

    var kind: Kind
    var surface = Surface.paper

    func makeBody(configuration: Configuration) -> some View {
        Pill(kind: kind, surface: surface, configuration: configuration)
    }

    /// `isEnabled` is read here because the environment of a `ButtonStyle` itself is not the button's.
    private struct Pill: View {
        var kind: Kind
        var surface: Surface
        var configuration: Configuration

        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.headline)
                .foregroundStyle(foreground)
                .padding(.vertical, HSSpacing.s)
                .padding(.horizontal, HSSpacing.m)
                .background(kind == .primary ? HSColor.accent : surface == .paper ? HSColor.paperRaised : HSColor.paper,
                            in: Capsule())
                .overlay {
                    if kind != .primary {
                        Capsule().strokeBorder(HSColor.hairline, lineWidth: 1)
                    }
                }
                .contentShape(Capsule())
                .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.45)
                .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
        }

        private var foreground: Color {
            switch kind {
            case .primary: HSColor.onAccent
            case .quiet: HSColor.ink
            case .stop: HSColor.stop
            }
        }
    }
}
