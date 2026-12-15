import HearingSenseDomain
import IslandPresentation
import SwiftUI

// Match strength on the island and the Lock Screen: a level of three, drawn as segments. It is an
// ordinal level from an uncalibrated score, so it is never a number, a percent or a filled gauge.
// Lit and unlit segments differ in thickness (or size) as well as colour, so the level does not
// depend on colour.

extension IslandContent {
    /// The level the island draws, or nil for none: only for an ordinary sound or a sound-led
    /// attention episode, and never on content that is no longer updated.
    public func shownMatchStrength(isStale: Bool = false) -> MatchStrength? {
        guard !isStale, mode == .ambient || mode == .attention else { return nil }
        return matchStrength
    }
}

/// Three arc segments around the icon, of which one, two or all three are lit. Fills its frame;
/// the opening is at the bottom.
public struct IslandMatchRing: View {
    let strength: MatchStrength
    let tint: Color

    /// 80° segments with 15° gaps, as fractions of the circle: 270° in all.
    private static let segments: [(from: CGFloat, to: CGFloat)] = [(0, 0.2222), (0.2639, 0.4861), (0.5278, 0.75)]

    public init(_ strength: MatchStrength, tint: Color) {
        self.strength = strength
        self.tint = tint
    }

    public var body: some View {
        ZStack {
            ForEach(Self.segments.indices, id: \.self) { index in
                let isLit = index < strength.level
                // Both widths share one centreline, half the lit width inside the frame.
                Circle()
                    .inset(by: IslandMetrics.ringLitWidth / 2)
                    .trim(from: Self.segments[index].from, to: Self.segments[index].to)
                    .stroke(isLit ? tint : IslandStyle.matchTrack,
                            style: StrokeStyle(lineWidth: isLit ? IslandMetrics.ringLitWidth : IslandMetrics.ringUnlitWidth,
                                               lineCap: .round))
            }
        }
        // A circle's path begins at three o'clock: turned so that the open quarter is at the bottom.
        .rotationEffect(.degrees(135))
        // The icon it surrounds carries the level as its accessibility value.
        .accessibilityHidden(true)
    }
}

/// The level as three dots, for the compact island, where a ring has no room: 16 × 4 pt.
public struct IslandMatchDots: View {
    let strength: MatchStrength
    let tint: Color

    public init(_ strength: MatchStrength, tint: Color) {
        self.strength = strength
        self.tint = tint
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { index in
                let isLit = index < strength.level
                Circle()
                    .fill(isLit ? tint : Color.white.opacity(0.45))
                    .frame(width: isLit ? 4 : 2, height: isLit ? 4 : 2)
                    .frame(width: 4, height: 4)
            }
        }
        .accessibilityHidden(true)
    }
}
