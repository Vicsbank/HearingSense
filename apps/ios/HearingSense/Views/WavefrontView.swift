import HearingSenseAudio
import IslandViews
import SwiftUI

/// The app icon's picture at full size: a sound's icon on a disc, and wavefronts leaving it to
/// the right until the panel's edge cuts them off. The wavefronts are the level meter: the louder
/// the microphone's input, the further out they are bright.
///
/// Decorative for VoiceOver; the sound's name is the text under it.
struct WavefrontView: View {
    var symbol: String
    var field: HSField
    /// The microphone level, 0 to 1. Ignored while the field is off.
    var level: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var symbolSize = HSLayout.heroSymbol

    static let count = 6
    /// Shown instead of the live level when Reduce Motion is on.
    static let steadyCount = 3

    var body: some View {
        let lit = litCount
        let centerX = HSSpacing.xl + HSLayout.heroDiameter / 2
        ZStack(alignment: .leading) {
            ForEach(0 ..< Self.count, id: \.self) { index in
                Wavefront(centerX: centerX,
                          radius: HSLayout.wavefrontFirstRadius + CGFloat(index) * HSLayout.wavefrontStep)
                    .stroke(field.wavefront(isLit: index < lit), lineWidth: HSLayout.wavefrontStroke)
            }
            SoundSymbolImage(symbol)
                .font(.system(size: min(symbolSize, HSLayout.heroSymbolLimit), weight: .semibold))
                .foregroundStyle(field.glyph)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: HSLayout.heroDiameter, height: HSLayout.heroDiameter)
                .background(field.disc, in: Circle())
                .padding(.leading, HSSpacing.xl)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: HSLayout.wavefrontHeight)
        .clipped()
        .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: lit)
        .accessibilityHidden(true)
    }

    private var litCount: Int {
        guard field.isColored else { return 0 }
        if reduceMotion { return Self.steadyCount }
        let reached = Int((min(max(level, 0), 1) * Double(Self.count)).rounded(.up))
        // One wavefront stays bright while listening, so silence does not look like "off".
        return max(reached, 1)
    }
}

/// One wavefront: an arc of 80 degrees to the right of the disc, around the disc's centre.
private struct Wavefront: Shape {
    var centerX: CGFloat
    var radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addArc(center: CGPoint(x: rect.minX + centerX, y: rect.midY), radius: radius,
                    startAngle: .degrees(-40), endAngle: .degrees(40), clockwise: false)
        return path
    }
}

/// `WavefrontView` fed with the live microphone level. A view of its own, so that the twelve
/// level readings a second redraw the wavefronts and nothing else on the screen.
struct LiveWavefrontView: View {
    @Environment(ListeningController.self) private var controller
    var symbol: String
    var field: HSField

    /// Ordinary surroundings are near -50 dBFS and loud ones near -20 dBFS; this range spreads
    /// them over the six wavefronts.
    private static let range: ClosedRange<Float> = -70 ... -10

    var body: some View {
        WavefrontView(symbol: symbol, field: field,
                      level: controller.state.isCapturing ? Double(controller.level.normalizedRMS(range: Self.range)) : 0)
    }
}
