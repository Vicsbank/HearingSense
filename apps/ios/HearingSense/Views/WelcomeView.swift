import IslandPresentation
import SwiftUI

/// What Hearing Sense does and what it does not do, in one screen, before the first microphone
/// prompt. Shown once after installation, and again from Settings ("How Hearing Sense Works").
///
/// It asks for nothing: iOS asks for the microphone at the first Start Listening.
struct WelcomeView: View {
    @Environment(\.dismiss) private var dismiss

    /// `@AppStorage` key: true once the screen has been closed.
    static let seenKey = "welcome.seen"

    /// UI tests, device checks and launch aids start the app with `--hs-…` arguments and expect
    /// the first screen; they never see the welcome.
    static var isSuppressedForLaunch: Bool {
        ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("--hs-") }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                WavefrontView(symbol: IslandSymbol.listening, field: .listening, level: 0.6)
                    .background(HSField.listening.background)
                    .clipShape(RoundedRectangle(cornerRadius: HSRadius.panel, style: .continuous))

                Text("Know what is around you while your headphones are on")
                    .font(.hsDisplay(.title))
                    .padding(.top, HSSpacing.xl)
                    .padding(.bottom, HSSpacing.s)
                    .accessibilityAddTraits(.isHeader)

                WelcomePoint(symbol: "dog", title: "Sounds become icons",
                             detail: "What Hearing Sense recognizes appears in the Dynamic Island and in the app.")
                WelcomePoint(symbol: "light.beacon.max", title: "Urgent sounds stand out",
                             detail: "For a siren, an alarm or a horn, the island expands if iOS allows it.")
                WelcomePoint(symbol: "text.bubble", title: "A summary when you ask",
                             detail: "The last two minutes of nearby speech, only if you turn transcription on.")
                WelcomePoint(symbol: "lock", title: "Everything stays on this iPhone",
                             detail: "No audio is stored or uploaded.")

                Text("Hearing Sense is an awareness aid. It can miss or misunderstand sounds and speech, "
                    + "and it is not a safety or emergency alert system.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.top, HSSpacing.m)
            }
            .padding(.horizontal, HSLayout.margin)
            .padding(.top, HSSpacing.l)
            .padding(.bottom, HSSpacing.l)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button {
                dismiss()
            } label: {
                Text("Continue")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: HSLayout.buttonLabelHeight)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .padding(.horizontal, HSLayout.margin)
            .padding(.vertical, HSSpacing.s)
            .background(Color(.systemBackground))
            .accessibilityIdentifier("welcome.continue")
        }
        .background(Color(.systemBackground))
    }
}

private struct WelcomePoint: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: HSSpacing.s) {
            Image(systemName: symbol)
                .font(.body)
                .foregroundStyle(.tint)
                .frame(width: HSLayout.rowGlyph, height: HSLayout.rowGlyph)
                .background(Color(.tertiarySystemFill), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, HSSpacing.xs)
        .accessibilityElement(children: .combine)
    }
}
