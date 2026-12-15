import ConversationUnderstanding
import HearingSenseDomain
import IslandPresentation
import IslandViews
import SwiftUI

/// The first screen. It answers three questions and nothing else: is Hearing Sense listening,
/// what does it hear, and how is it switched on and off. Everything else is in History and
/// Settings.
struct HomeView: View {
    @Environment(ListeningController.self) private var controller
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var asksForTranscription = false
    var showConversation: () -> Void

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    header
                    Spacer(minLength: HSSpacing.xl)
                    hero
                    Spacer(minLength: HSSpacing.xl)
                    controls
                }
                .padding(.horizontal, HSLayout.margin)
                .padding(.top, HSSpacing.xs)
                .padding(.bottom, HSSpacing.l)
                .frame(minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(HSColor.paper)
        // The clay accent belongs to this screen only; History, Settings and the tab bar keep theirs.
        .tint(HSColor.accent)
        .toolbar(.hidden, for: .navigationBar)
        .alert("Turn On Transcription?", isPresented: $asksForTranscription) {
            Button("Turn On") { controller.speech.setTranscriptionEnabled(true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Summary needs Transcribe Nearby Speech. Speech from before it is on cannot be summarized.")
        }
    }

    // MARK: - Title and status

    private var header: some View {
        VStack(alignment: .leading, spacing: HSSpacing.xxs + 2) {
            // Small on purpose: the heard sound is this screen's headline.
            Text("Hearing Sense")
                .font(.title2.weight(.medium))
                .fontDesign(.serif)
                .foregroundStyle(HSColor.ink)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: HSSpacing.xs) {
                statusDot
                    .frame(width: HSLayout.statusDot, height: HSLayout.statusDot)
                    .accessibilityHidden(true)
                Text(statusTitle)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(HSColor.inkSecondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("home.status")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var statusTitle: String {
        switch controller.state {
        case .idle: return "Off"
        case .listening:
            #if DEBUG
            if controller.sessionIsSynthetic { return "Listening · Test mode, microphone off" }
            #endif
            return "Listening"
        default: return controller.state.title
        }
    }

    /// Off is a hollow dot, so that it differs from every other state in shape and not only in colour.
    @ViewBuilder private var statusDot: some View {
        switch controller.state {
        case .idle: Circle().strokeBorder(HSColor.track, lineWidth: 1.5)
        case .listening: Circle().fill(HSColor.accent)
        case .starting, .requestingPermission: Circle().fill(HSColor.track)
        default: Circle().fill(HSColor.high)
        }
    }

    // MARK: - The current sound

    private struct Sound {
        var symbol: String
        var title: String
        var detail: String?
        var tint: Color = HSColor.accent
        /// Listening and not paused: the mark is tinted and has its halo.
        var isOn = false
        var strength: MatchStrength?
        /// High and urgent only; lower priorities are not singled out.
        var priority: AttentionPriority?
        var isUncertain = false

        /// Listening with nothing recognized shows the app's own glyph, as the island does.
        var usesBrandMark: Bool { isOn && symbol == IslandSymbol.listening }

        /// "Strong match" and so on. Only a faint match is also called uncertain, which avoids
        /// "Strong match · not certain".
        var matchWord: String? {
            guard let strength else { return nil }
            return isUncertain && strength == .faint ? "\(strength.displayName) · not certain" : strength.displayName
        }
    }

    /// What the Dynamic Island shows right now, in words; the recognizer's own newest event when
    /// the Live Activity is switched off.
    private var sound: Sound {
        guard controller.state.isCapturing else {
            let isPaused = controller.state == .interrupted
            return Sound(symbol: isPaused ? IslandSymbol.paused : IslandSymbol.listening,
                         title: isPaused ? "Paused" : "Not Listening")
        }
        let scene = controller.scene.estimate?.scene.title
        if let content = controller.liveActivity.content {
            switch content.mode {
            case .ambient:
                return Sound(symbol: content.symbolName, title: content.spokenLabel, detail: scene, isOn: true,
                             strength: matchStrength(of: content), isUncertain: content.isUncertain)
            case .attention:
                let title = content.headlineIsSpeech ? "Nearby Speech" : content.headline ?? content.spokenLabel
                let priority = content.priority.flatMap { $0 >= .high ? $0 : nil }
                let tint = switch priority {
                case .urgent: HSColor.urgent
                case .high: HSColor.high
                default: HSColor.accent
                }
                return Sound(symbol: content.symbolName, title: title, detail: scene, tint: tint, isOn: true,
                             strength: matchStrength(of: content), priority: priority, isUncertain: content.isUncertain)
            case .paused:
                return Sound(symbol: IslandSymbol.paused, title: "Paused")
            case .listening:
                break
            }
        } else if let event = controller.recognition.activeEvents.first {
            // Speech gets no level here either, as on the island.
            let strength = event.kind.id == MatchStrength.speechKindID ? nil : MatchStrength.assess(event.evidence)
            return Sound(symbol: SoundSymbolCatalog.symbol(for: event).name, title: SoundSymbolCatalog.spokenName(for: event),
                         detail: scene, isOn: true, strength: strength)
        }
        return Sound(symbol: IslandSymbol.listening, title: "Listening", detail: scene, isOn: true)
    }

    /// The level beside the sound the island shows. An ordinal level from an uncalibrated score,
    /// not a probability. Speech gets none: a summary headline is not a classifier match, and the
    /// pipeline gives the classifier's own speech kind no level.
    private func matchStrength(of content: IslandContent) -> MatchStrength? {
        guard !content.headlineIsSpeech, let shown = content.matchStrength else { return nil }
        // The island's copy can lag, because a change of level alone is never sent to it. Correct
        // upward only, for an ordinary sound with the same icon.
        if content.mode == .ambient,
           let live = controller.recognition.activeEvents.first(where: {
               SoundSymbolCatalog.symbol(for: $0).name == content.symbolName
           })
        {
            return max(shown, MatchStrength.assess(live.evidence))
        }
        return shown
    }

    private var hero: some View {
        let sound = sound
        return VStack(spacing: HSSpacing.l) {
            HomeHeroMark(symbol: sound.symbol, usesBrandMark: sound.usesBrandMark, isOn: sound.isOn, tint: sound.tint,
                         strength: sound.strength)
            VStack(spacing: HSSpacing.s) {
                if let priority = sound.priority {
                    HomePriorityChip(priority: priority)
                        .transition(.opacity)
                }
                VStack(spacing: HSSpacing.xxs + 2) {
                    Text(sound.title)
                        .font(.largeTitle.weight(.medium))
                        .fontDesign(.serif)
                        .foregroundStyle(HSColor.ink)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                        .contentTransition(.opacity)
                    VStack(spacing: 2) {
                        if let word = sound.matchWord {
                            Text(word)
                                .font(.subheadline.weight(.medium))
                                .contentTransition(.opacity)
                                .transition(.opacity)
                        }
                        if let detail = sound.detail {
                            Text(detail)
                                .font(.subheadline)
                        }
                    }
                    .foregroundStyle(HSColor.inkSecondary)
                    .multilineTextAlignment(.center)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .animation(reduceMotion ? Animation.easeInOut(duration: 0.2) : Animation.default, value: sound.title)
        .animation(HomeMotion.change(reduceMotion: reduceMotion), value: sound.strength)
        .animation(HomeMotion.change(reduceMotion: reduceMotion), value: sound.priority)
        // One element: "Urgent priority, Siren, Strong match, Traffic nearby". The mark is decorative.
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
        .accessibilityHint(sound.strength == nil ? "" : MatchStrength.accessibilityHint)
        .accessibilityIdentifier("home.sound")
    }

    // MARK: - Controls

    private var controls: some View {
        let state = controller.state
        return VStack(spacing: HSSpacing.s) {
            if state == .permissionDenied, let settings = URL(string: UIApplication.openSettingsURLString) {
                Link("Allow Microphone Access…", destination: settings)
                    .font(.body)
                    .frame(minHeight: HSLayout.minimumHitTarget)
            }
            if state.isCapturing {
                // Side by side while both labels fit on one line; stacked at large text sizes.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: HSSpacing.s) {
                        summaryButton(onOneLine: true)
                        stopButton(onOneLine: true)
                    }
                    VStack(spacing: HSSpacing.s) {
                        summaryButton(onOneLine: false)
                        stopButton(onOneLine: false)
                    }
                }
            } else if state.canStop {
                // Starting, or paused by the system: nothing to summarize, but it can be stopped.
                stopButton(onOneLine: false)
            } else {
                Button {
                    Task { await controller.start() }
                } label: {
                    buttonLabel("Start Listening", systemImage: "mic.fill", onOneLine: false)
                }
                .buttonStyle(HSPillButtonStyle(kind: .primary))
                .disabled(!state.canStart)
                .accessibilityHint("Turns on the microphone and recognizes sounds around you.")
                .accessibilityIdentifier("start-listening")
            }
        }
    }

    private func summaryButton(onOneLine: Bool) -> some View {
        Button {
            let conversation = controller.conversation
            guard controller.speech.isTranscriptionEnabled else {
                asksForTranscription = true
                return
            }
            conversation.summarize()
        } label: {
            buttonLabel("Summary", systemImage: "text.bubble", onOneLine: onOneLine)
        }
        .buttonStyle(HSPillButtonStyle(kind: .quiet))
        .accessibilityHint("Summarizes the last two minutes of speech.")
        .accessibilityIdentifier("conversation.summarize")
    }

    private func stopButton(onOneLine: Bool) -> some View {
        Button {
            Task { await controller.stop() }
        } label: {
            buttonLabel("Stop Listening", systemImage: "stop.fill", onOneLine: onOneLine)
        }
        .buttonStyle(HSPillButtonStyle(kind: .stop))
        .accessibilityHint("Turns off the microphone.")
        .accessibilityIdentifier("stop-listening")
    }

    /// `onOneLine` keeps the label at its full one-line width, so that `ViewThatFits` rejects the
    /// side-by-side row when the two labels do not fit, in place of truncating them.
    @ViewBuilder
    private func buttonLabel(_ title: String, systemImage: String, onOneLine: Bool) -> some View {
        if onOneLine {
            Label(title, systemImage: systemImage)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .frame(maxWidth: .infinity, minHeight: HSLayout.buttonLabelHeight)
        } else {
            Label(title, systemImage: systemImage)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: HSLayout.buttonLabelHeight)
        }
    }
}
