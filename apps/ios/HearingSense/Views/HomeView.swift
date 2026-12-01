import ConversationUnderstanding
import HearingSenseDomain
import IslandPresentation
import IslandViews
import SwiftUI

/// The first screen. It answers three questions: is Hearing Sense listening, what does it hear,
/// and how is it switched on and off. Under the answer, the sounds it recognized a moment ago.
/// Everything else is in History and Settings.
///
/// The panel at the top is the app icon at full size, and its colour is the state, readable at
/// arm's length: neutral while off, teal while listening, amber or red for a sound that needs
/// attention. See `HSField`.
struct HomeView: View {
    @Environment(ListeningController.self) private var controller
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var asksForTranscription = false
    var showConversation: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                panel
                if controller.state.isCapturing {
                    HeardRecently()
                } else {
                    ActionButtonHint()
                }
            }
            .padding(.horizontal, HSLayout.margin)
            .padding(.top, HSSpacing.xs)
            .padding(.bottom, HSSpacing.l)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom, spacing: 0) { controls }
        .background(Color(.systemBackground))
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
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                title
                Spacer(minLength: HSSpacing.m)
                status
            }
            VStack(alignment: .leading, spacing: HSSpacing.xxs) {
                title
                status
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, HSSpacing.xxs)
        .padding(.bottom, HSSpacing.s)
    }

    private var title: some View {
        Text("Hearing Sense")
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
    }

    private var status: some View {
        HStack(spacing: HSSpacing.xs) {
            Circle()
                .fill(statusColor)
                .frame(width: HSLayout.statusDot, height: HSLayout.statusDot)
                .accessibilityHidden(true)
            Text(statusTitle)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("home.status")
    }

    private var statusTitle: String {
        switch controller.state {
        case .idle: return "Off"
        case .listening:
            #if DEBUG
            if controller.sessionIsSynthetic { return "Listening, test mode, microphone off" }
            #endif
            return "Listening"
        default: return controller.state.title
        }
    }

    private var statusColor: Color {
        switch controller.state {
        case .listening: .green
        case .idle: Color(.systemGray3)
        case .starting, .requestingPermission: .yellow
        default: .orange
        }
    }

    // MARK: - The current sound

    private struct Sound: Equatable {
        var symbol: String
        var title: String
        var detail: String?
        var field = HSField.off
        /// The priority in words ("Urgent priority"), for a sound that needs attention.
        var mark: String?
        var needsAcknowledgement = false
    }

    /// What the Dynamic Island shows right now, in words; the recognizer's own newest event when
    /// the Live Activity is switched off.
    private var sound: Sound {
        let state = controller.state
        guard state.isCapturing else {
            switch state {
            case .idle:
                return Sound(symbol: IslandSymbol.listening, title: "Not Listening",
                             detail: "Turn on listening to see the sounds around you, here and in the Dynamic Island.")
            case .interrupted:
                return Sound(symbol: IslandSymbol.paused, title: "Paused", detail: state.detail)
            default:
                return Sound(symbol: IslandSymbol.listening, title: state.title, detail: state.detail)
            }
        }
        let scene = controller.scene.estimate?.scene.title
        if let content = controller.liveActivity.content {
            switch content.mode {
            case .ambient:
                return Sound(symbol: content.symbolName, title: content.spokenLabel, detail: scene, field: .listening)
            case .attention:
                let title = content.headlineIsSpeech ? "Nearby Speech" : content.headline ?? content.spokenLabel
                var sound = Sound(symbol: content.symbolName, title: title, detail: scene, field: .listening,
                                  needsAcknowledgement: content.needsAcknowledgement)
                if let priority = content.priority, priority >= .high {
                    sound.field = priority == .urgent ? .urgent : .caution
                    sound.mark = "\(priority.displayName) priority"
                }
                return sound
            case .paused:
                return Sound(symbol: IslandSymbol.paused, title: "Paused")
            case .listening:
                break
            }
        } else if let event = controller.recognition.activeEvents.first {
            return Sound(symbol: SoundSymbolCatalog.symbol(for: event).name, title: SoundSymbolCatalog.spokenName(for: event),
                         detail: scene, field: .listening)
        }
        return Sound(symbol: IslandSymbol.listening, title: "Listening", detail: scene, field: .listening)
    }

    private var panel: some View {
        let sound = sound
        let field = sound.field
        let shape = RoundedRectangle(cornerRadius: HSRadius.panel, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            LiveWavefrontView(symbol: sound.symbol, field: field)
            VStack(alignment: .leading, spacing: HSSpacing.xs) {
                VStack(alignment: .leading, spacing: HSSpacing.xxs) {
                    if let mark = sound.mark {
                        // The priority in words and a symbol; the field's colour only repeats it.
                        Label(mark, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(field.ink)
                    }
                    Text(sound.title)
                        .font(.hsDisplay(.largeTitle))
                        .foregroundStyle(field.ink)
                        .minimumScaleFactor(0.8)
                        .contentTransition(.opacity)
                    if let detail = sound.detail {
                        Text(detail)
                            .font(field.isColored ? .title3 : .body)
                            .foregroundStyle(field.secondaryInk)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
                .accessibilityIdentifier("home.sound")

                if sound.needsAcknowledgement {
                    // The same control as "Got It" in the expanded Dynamic Island.
                    Button("Got It") { controller.liveActivity.acknowledgeAlerts() }
                        .buttonStyle(.plain)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(field.ink)
                        .padding(.horizontal, HSSpacing.m)
                        .frame(minHeight: HSLayout.minimumHitTarget)
                        .background(.white.opacity(0.2), in: Capsule())
                        .padding(.top, HSSpacing.xs)
                        .accessibilityHint("Clears the warning. Hearing Sense keeps listening.")
                        .accessibilityIdentifier("home.acknowledge")
                }
            }
            .padding(.horizontal, HSSpacing.xl)
            .padding(.bottom, HSSpacing.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(field.background, in: shape)
        .clipShape(shape)
        .animation(.default, value: sound)
    }

    // MARK: - Controls

    private var controls: some View {
        let state = controller.state
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: HSSpacing.s)) : AnyLayout(HStackLayout(spacing: HSSpacing.s))
        return VStack(spacing: HSSpacing.s) {
            if state == .permissionDenied, let settings = URL(string: UIApplication.openSettingsURLString) {
                Link("Allow Microphone Access…", destination: settings)
                    .font(.body)
                    .frame(minHeight: HSLayout.minimumHitTarget)
            }
            layout {
                if state.isCapturing {
                    Button {
                        guard controller.speech.isTranscriptionEnabled else {
                            asksForTranscription = true
                            return
                        }
                        controller.conversation.summarize()
                    } label: {
                        buttonLabel("Summary", systemImage: "text.bubble")
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityHint("Summarizes the last two minutes of speech.")
                    .accessibilityIdentifier("conversation.summarize")
                }
                if state.canStop {
                    Button {
                        Task { await controller.stop() }
                    } label: {
                        // Beside Summary there is room for one word; VoiceOver hears the full name.
                        buttonLabel(state.isCapturing ? "Stop" : "Stop Listening", systemImage: "stop.fill")
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)
                    .accessibilityLabel("Stop Listening")
                    .accessibilityHint("Turns off the microphone.")
                    .accessibilityIdentifier("stop-listening")
                } else {
                    Button {
                        Task { await controller.start() }
                    } label: {
                        buttonLabel("Start Listening", systemImage: "mic.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!state.canStart)
                    .accessibilityHint("Turns on the microphone and recognizes sounds around you.")
                    .accessibilityIdentifier("start-listening")
                }
            }
        }
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .padding(.horizontal, HSLayout.margin)
        .padding(.vertical, HSSpacing.s)
        .frame(maxWidth: .infinity)
        .background(Color(.systemBackground))
    }

    private func buttonLabel(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: HSLayout.buttonLabelHeight)
    }
}

// MARK: - Heard recently

/// The newest recognized sounds, from the recognizer's in-memory list: a sound's kind and the
/// time, nothing else. The list is emptied when listening stops.
private struct HeardRecently: View {
    @Environment(ListeningController.self) private var controller

    private static let limit = 4

    var body: some View {
        let events = Array(controller.recognition.history.prefix(Self.limit))
        VStack(alignment: .leading, spacing: 0) {
            Text("Heard recently")
                .font(.headline)
                .padding(.top, HSSpacing.xl)
                .padding(.bottom, HSSpacing.xs)
                .accessibilityAddTraits(.isHeader)
            if events.isEmpty {
                Text("Sounds that Hearing Sense recognizes are listed here.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(events) { event in
                    HeardRow(event: event)
                    if event.id != events.last?.id { Divider() }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, HSSpacing.xxs)
        .accessibilityIdentifier("home.heard")
    }
}

private struct HeardRow: View {
    let event: ConfirmedAcousticEvent

    var body: some View {
        HStack(spacing: HSSpacing.s) {
            SoundSymbolImage(SoundSymbolCatalog.symbol(for: event).name)
                .font(.body)
                .foregroundStyle(.tint)
                .frame(width: HSLayout.rowGlyph, height: HSLayout.rowGlyph)
                .background(Color(.tertiarySystemFill), in: Circle())
                .accessibilityHidden(true)
            Text(SoundSymbolCatalog.spokenName(for: event))
                .font(.body)
            Spacer(minLength: HSSpacing.xs)
            if event.isActive {
                Text("Now")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.tint)
            } else {
                Text(event.confirmedDate, format: .dateTime.hour().minute())
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .frame(minHeight: HSLayout.minimumHitTarget)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - While off

/// Under the panel while listening is off: the one thing worth setting up before going out.
private struct ActionButtonHint: View {
    var body: some View {
        NavigationLink {
            ActionButtonSetupView()
        } label: {
            HStack(spacing: HSSpacing.s) {
                Image(systemName: "button.vertical.left.press")
                    .font(.body)
                    .foregroundStyle(.tint)
                    .frame(width: HSLayout.rowGlyph, height: HSLayout.rowGlyph)
                    .background(Color(.tertiarySystemFill), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Use the Action Button")
                        .font(.body)
                        .foregroundStyle(.primary)
                    Text("Turn listening on or off without opening the app.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: HSSpacing.xs)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: HSLayout.minimumHitTarget)
        }
        .padding(.top, HSSpacing.l)
        .padding(.horizontal, HSSpacing.xxs)
        .accessibilityIdentifier("home.action-button")
    }
}
