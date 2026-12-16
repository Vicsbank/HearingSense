import ActivityKit
import HearingSenseAudio
import ModelDelivery
import SwiftUI
import UserNotifications

// The first-launch guide. One screen per decision, in this order:
//
//   welcome → limits → microphone → Live Activity → speech → summary model → (notifications) → ready
//
// - Every system prompt comes after a screen that says what the permission is for, and only when
//   the user presses the button that asks for it.
// - Notifications are asked for only when a model download is on the way: its completion is the
//   one notification the app sends. Sound alerts use the Live Activity, not notifications.
// - Speech transcription has no system prompt (on-device `SpeechTranscriber`); the screen is the
//   app's own switch, off unless the user turns it on.
// - Nothing here is required: every step can be passed with "Not Now", and all of it is in
//   Settings afterwards.

struct OnboardingView: View {
    enum Step: String, CaseIterable {
        case welcome, limits, microphone, liveActivity, speech, model, notifications, ready
    }

    @Environment(ListeningController.self) private var controller
    @State private var step: Step
    @State private var model = SummaryModelController.shared
    var onFinish: (_ startListening: Bool) -> Void

    init(onFinish: @escaping (_ startListening: Bool) -> Void) {
        self.onFinish = onFinish
        #if DEBUG
        _step = State(initialValue: OnboardingState.requestedStep.flatMap(Step.init(rawValue:)) ?? .welcome)
        #else
        _step = State(initialValue: .welcome)
        #endif
    }

    var body: some View {
        ZStack {
            Group {
                switch step {
                case .welcome: WelcomeStep(next: advance)
                case .limits: LimitsStep(next: advance)
                case .microphone: MicrophoneStep(next: advance)
                case .liveActivity: LiveActivityStep(next: advance)
                case .speech: SpeechStep(next: advance)
                case .model: ModelStep(model: model, next: advance)
                case .notifications: NotificationsStep(next: advance)
                case .ready: ReadyStep(model: model, finish: onFinish)
                }
            }
            .id(step)
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                    removal: .move(edge: .leading).combined(with: .opacity)))
        }
        .hsScreen()
        .accessibilityIdentifier("onboarding.\(step.rawValue)")
    }

    private func advance() {
        Task {
            var next = Step.allCases[min(Step.allCases.count - 1, (Step.allCases.firstIndex(of: step) ?? 0) + 1)]
            if next == .notifications {
                // Only when there is something to notify about, and only if not answered before.
                let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
                if !(model.isRequested || model.isActive) || status != .notDetermined { next = .ready }
            }
            withAnimation(.snappy) { step = next }
        }
    }
}

// MARK: - Layout shared by the steps

private struct StepLayout<Content: View, Actions: View>: View {
    let symbol: String
    var tint: Color = HSColor.accent
    let title: String
    @ViewBuilder var content: Content
    @ViewBuilder var actions: Actions
    @ScaledMetric(relativeTo: .largeTitle) private var symbolSize: CGFloat = 40

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HSSpacing.l) {
                Image(systemName: symbol)
                    .font(.system(size: min(symbolSize, 64), weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(tint)
                    .frame(width: 88, height: 88)
                    .background(tint.opacity(0.12), in: Circle())
                    .accessibilityHidden(true)
                Text(title)
                    .hsDisplayFont(.largeTitle)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, HSLayout.margin)
            .padding(.top, HSSpacing.xxl)
            .padding(.bottom, HSSpacing.l)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: HSSpacing.xs) { actions }
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .padding(.horizontal, HSLayout.margin)
                .padding(.top, HSSpacing.s)
                .padding(.bottom, HSSpacing.xs)
                .background(HSColor.paper)
                // A step longer than the screen (large text sizes) fades out above the buttons
                // instead of being cut in the middle of a line, which shows that it scrolls.
                .overlay(alignment: .top) {
                    LinearGradient(colors: [HSColor.paper.opacity(0), HSColor.paper], startPoint: .top, endPoint: .bottom)
                        .frame(height: HSSpacing.l)
                        .offset(y: -HSSpacing.l)
                        .allowsHitTesting(false)
                }
        }
    }
}

private struct PrimaryButton: View {
    let title: String
    var identifier = "onboarding.primary"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: HSLayout.buttonLabelHeight)
        }
        .buttonStyle(HSPillButtonStyle(kind: .primary))
        .accessibilityIdentifier(identifier)
    }
}

private struct SecondaryButton: View {
    let title: String
    var identifier = "onboarding.secondary"
    let action: () -> Void

    var body: some View {
        Button(title, action: action)
            .buttonStyle(HSTextButtonStyle())
            .font(.body)
            .frame(maxWidth: .infinity, minHeight: HSLayout.minimumHitTarget)
            .accessibilityIdentifier(identifier)
    }
}

private struct Paragraph: View {
    let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        Text(text)
            .font(.body)
            .foregroundStyle(HSColor.inkSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct Point: View {
    let symbol: String
    let title: LocalizedStringKey
    var detail: LocalizedStringKey?

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: HSSpacing.xxs) {
                Text(title).font(.headline)
                if let detail {
                    Text(detail).font(.subheadline).foregroundStyle(HSColor.inkSecondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 32)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A fact about the current state ("Microphone access is on").
private struct StatusLine: View {
    let symbol: String
    let color: Color
    let text: LocalizedStringKey

    var body: some View {
        Label {
            Text(text).font(.subheadline.weight(.medium))
        } icon: {
            Image(systemName: symbol).foregroundStyle(color)
        }
        .padding(.vertical, HSSpacing.xs)
        .padding(.horizontal, HSSpacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HSColor.paperRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private var settingsURL: URL? { URL(string: UIApplication.openSettingsURLString) }

// MARK: - Steps

private struct WelcomeStep: View {
    let next: () -> Void

    var body: some View {
        StepLayout(symbol: "ear", title: "Welcome to Hearing Sense") {
            Paragraph("Stay aware of what is happening around you while you wear noise-cancelling headphones.")
            VStack(alignment: .leading, spacing: HSSpacing.m) {
                Point(symbol: "waveform", title: "Sounds around you",
                      detail: "An icon in the Dynamic Island shows what Hearing Sense hears: a doorbell, a dog, traffic.")
                Point(symbol: "exclamationmark.triangle", title: "Sounds made to be noticed",
                      detail: "Sirens, alarms, horns, knocking and breaking glass ask for your attention.")
                Point(symbol: "text.bubble", title: "What was just said",
                      detail: "Ask for a summary of the last two minutes of conversation.")
            }
            Paragraph("Everything is processed on this iPhone. Audio is never recorded or uploaded.")
        } actions: {
            PrimaryButton(title: "Continue", action: next)
        }
    }
}

private struct LimitsStep: View {
    let next: () -> Void

    var body: some View {
        StepLayout(symbol: "hand.raised", tint: HSColor.high, title: "An awareness aid, not a safety system") {
            Paragraph("Hearing Sense helps you notice sounds. Do not rely on it for your safety.")
            VStack(alignment: .leading, spacing: HSSpacing.m) {
                Point(symbol: "questionmark.circle", title: "It can be wrong",
                      detail: "It can miss a sound, name it wrongly or notice it late. Summaries can leave things out.")
                Point(symbol: "bell.slash", title: "It is not an emergency alert system",
                      detail: "It does not replace smoke or other alarms, hearing assistance or emergency services. iOS decides whether an alert appears.")
                Point(symbol: "figure.walk", title: "Keep paying attention",
                      detail: "In traffic and wherever safety depends on hearing, take your headphones off or use transparency.")
            }
        } actions: {
            PrimaryButton(title: "I Understand", action: next)
        }
    }
}

private struct MicrophoneStep: View {
    let next: () -> Void
    @State private var permission = MicrophonePermission.current
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        StepLayout(symbol: "mic", title: "Microphone") {
            Paragraph("Hearing Sense uses the microphone to recognize sounds around you, only while listening is on.")
            VStack(alignment: .leading, spacing: HSSpacing.m) {
                Point(symbol: "memorychip", title: "Analyzed on this iPhone, in memory")
                Point(symbol: "icloud.slash", title: "Never recorded, saved or uploaded")
                Point(symbol: "dot.radiowaves.left.and.right", title: "iOS shows the orange microphone dot while it is on")
            }
            switch permission {
            case .granted:
                StatusLine(symbol: "checkmark.circle.fill", color: HSColor.positive, text: "Microphone access is on.")
            case .denied:
                StatusLine(symbol: "xmark.circle.fill", color: HSColor.caution,
                           text: "Microphone access is off. Hearing Sense cannot listen until you turn it on in Settings.")
            case .undetermined:
                EmptyView()
            }
        } actions: {
            switch permission {
            case .undetermined:
                PrimaryButton(title: "Allow Microphone") {
                    Task {
                        permission = await MicrophonePermission.request()
                        if permission == .granted { next() }
                    }
                }
                SecondaryButton(title: "Not Now", action: next)
            case .granted:
                PrimaryButton(title: "Continue", action: next)
            case .denied:
                if let settingsURL {
                    Link(destination: settingsURL) {
                        Text("Open Settings")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: HSLayout.buttonLabelHeight)
                    }
                    .buttonStyle(HSPillButtonStyle(kind: .primary))
                }
                SecondaryButton(title: "Continue Without Microphone", action: next)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { permission = MicrophonePermission.current }
        }
    }
}

private struct LiveActivityStep: View {
    let next: () -> Void
    @State private var isEnabled = ActivityAuthorizationInfo().areActivitiesEnabled
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        StepLayout(symbol: "platter.filled.top.iphone", title: "Dynamic Island and Lock Screen") {
            Paragraph("While listening, Hearing Sense shows a Live Activity, so you see sounds without opening the app.")
            VStack(alignment: .leading, spacing: HSSpacing.m) {
                Point(symbol: "ear", title: "The current sound as an icon")
                Point(symbol: "exclamationmark.triangle", title: "Important sounds stay until you tap Got It")
                Point(symbol: "lock", title: "On the Lock Screen: icons only, never spoken words")
            }
            if isEnabled {
                Paragraph("The first time it appears on the Lock Screen, iOS asks whether to keep it. Choose **Allow**.")
            } else {
                StatusLine(symbol: "xmark.circle.fill", color: HSColor.caution,
                           text: "Live Activities are turned off for Hearing Sense. Turn them on in Settings to see sounds outside the app.")
            }
        } actions: {
            if !isEnabled, let settingsURL {
                Link(destination: settingsURL) {
                    Text("Open Settings")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: HSLayout.buttonLabelHeight)
                }
                .buttonStyle(HSPillButtonStyle(kind: .primary))
                SecondaryButton(title: "Continue", action: next)
            } else {
                PrimaryButton(title: "Continue", action: next)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { isEnabled = ActivityAuthorizationInfo().areActivitiesEnabled }
        }
    }
}

private struct SpeechStep: View {
    @Environment(ListeningController.self) private var controller
    let next: () -> Void

    var body: some View {
        StepLayout(symbol: "captions.bubble", title: "Speech transcription") {
            Paragraph("For a conversation summary, Hearing Sense has to turn nearby speech into text. This is optional and off until you turn it on.")
            VStack(alignment: .leading, spacing: HSSpacing.m) {
                Point(symbol: "iphone", title: "Transcribed on this iPhone",
                      detail: "Speech is not sent to Apple or anyone else.")
                Point(symbol: "timer", title: "Kept for two minutes, in memory",
                      detail: "Only a summary you ask for is saved. No audio and no transcript is stored.")
                Point(symbol: "person.2", title: "Other people's words",
                      detail: "Tell the people you talk with, and follow the rules that apply where you are.")
            }
            Paragraph("English only for now. The first time, iOS downloads Apple's speech model for English. You can change this at any time in Settings.")
        } actions: {
            PrimaryButton(title: "Turn On Transcription") {
                controller.speech.setTranscriptionEnabled(true)
                next()
            }
            SecondaryButton(title: "Not Now") {
                next()
            }
        }
    }
}

private struct ModelStep: View {
    let model: SummaryModelController
    let next: () -> Void
    @State private var asksAboutCellular = false

    var body: some View {
        StepLayout(symbol: "cpu", title: "Summary model") {
            if !SummaryModelController.deviceCanRunModel {
                unsupported
            } else {
                Paragraph("Summaries are written by a language model that runs on this iPhone. It is not part of the app: download it once, \(model.totalBytes.formattedAsFileSize).")
                if model.snapshot.phase != .idle || model.snapshot.completedBytes > 0 {
                    SummaryModelStatusView(model: model)
                }
                if !model.isInstalled {
                    Paragraph(model.appleModelIsAvailable
                        ? "You can skip this. Summaries are then written by Apple Intelligence on this iPhone, and you can download the model later in Settings."
                        : "You can skip this and download the model later in Settings. Until then, summaries are not available; sound awareness works without it.")
                    Paragraph("The download comes from Hugging Face, the model's public host. Only the request for the files is sent: no audio, no text, no account.")
                }
            }
        } actions: {
            actions
        }
        .confirmationDialog("You are not on Wi-Fi", isPresented: $asksAboutCellular, titleVisibility: .visible) {
            Button("Download Now") { model.start(allowCellular: true) }
            Button("Wait for Wi-Fi") { model.start(allowCellular: false) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The download is \(model.remainingBytes.formattedAsFileSize) and may count against your data plan.")
        }
    }

    @ViewBuilder private var unsupported: some View {
        if model.appleModelIsAvailable {
            Paragraph("On this iPhone, summaries are written by Apple Intelligence. Nothing has to be downloaded.")
        } else {
            Paragraph("Conversation summaries need more memory than this iPhone has, or Apple Intelligence turned on. Sound awareness works without them.")
        }
    }

    @ViewBuilder private var actions: some View {
        if !SummaryModelController.deviceCanRunModel || model.isInstalled {
            PrimaryButton(title: "Continue", action: next)
        } else if model.isActive || model.isRequested {
            PrimaryButton(title: "Continue", action: next)
            SecondaryButton(title: "Pause Download", identifier: "onboarding.model.pause") { model.pause() }
        } else {
            PrimaryButton(title: model.snapshot.completedBytes > 0 ? "Continue Download" : "Download", identifier: "onboarding.model.download") {
                Task {
                    if await model.connectionForDownload() == .metered { asksAboutCellular = true } else { model.start(allowCellular: false) }
                }
            }
            SecondaryButton(title: model.appleModelIsAvailable ? "Skip and Use Apple Intelligence" : "Skip for Now",
                            action: next)
        }
    }
}

/// The download's state in words and a progress bar. Also used in Settings.
struct SummaryModelStatusView: View {
    let model: SummaryModelController

    var body: some View {
        let snapshot = model.snapshot
        VStack(alignment: .leading, spacing: HSSpacing.xs) {
            switch snapshot.phase {
            case .installed:
                Label("Downloaded and verified", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(HSColor.positive)
            case .verifying:
                ProgressView(value: 1)
                Text("Verifying…").font(.subheadline).foregroundStyle(HSColor.inkSecondary)
            case .downloading:
                ProgressView(value: snapshot.fraction)
                Text(progressText).font(.subheadline).foregroundStyle(HSColor.inkSecondary).monospacedDigit()
                Text(waitingText ?? "You can keep using Hearing Sense. The download continues in the background.")
                    .font(.footnote).foregroundStyle(HSColor.inkSecondary)
            case .failed(let failure):
                if snapshot.completedBytes > 0 { ProgressView(value: snapshot.fraction) }
                Label(Self.message(for: failure, isRetrying: model.isRequested), systemImage: "exclamationmark.circle")
                    .font(.subheadline)
                    .foregroundStyle(HSColor.caution)
            case .idle:
                if snapshot.completedBytes > 0 {
                    ProgressView(value: snapshot.fraction)
                    Text("Paused · \(progressText)").font(.subheadline).foregroundStyle(HSColor.inkSecondary).monospacedDigit()
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("summaryModel.status")
    }

    private var progressText: String {
        "\(model.snapshot.completedBytes.formattedAsFileSize) of \(model.snapshot.totalBytes.formattedAsFileSize)"
    }

    private var waitingText: String? {
        switch model.connection {
        case .offline: "Waiting for an internet connection…"
        case .metered: model.allowsCellular ? nil : "Waiting for Wi-Fi…"
        case .wifi: nil
        }
    }

    static func message(for failure: ModelDownloader.Failure, isRetrying: Bool) -> String {
        switch failure {
        case .network: isRetrying ? "The connection was lost. The download continues when you are back online."
            : "The connection was lost. What has arrived is kept."
        case .server: "The server did not send the files. Try again later."
        case .corrupt: "A file arrived damaged and was removed. Try again."
        case .disk: "The files could not be saved on this iPhone."
        case .insufficientSpace: "There is not enough free storage for the download."
        }
    }
}

private struct NotificationsStep: View {
    let next: () -> Void

    var body: some View {
        StepLayout(symbol: "bell.badge", title: "Know when the download is done") {
            Paragraph("Hearing Sense can send you one notification when the summary model has finished downloading in the background.")
            Paragraph("That is the only notification it sends. Sounds are shown in the Dynamic Island and on the Lock Screen, not as notifications.")
        } actions: {
            PrimaryButton(title: "Allow Notifications") {
                Task {
                    _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
                    next()
                }
            }
            SecondaryButton(title: "Not Now", action: next)
        }
    }
}

private struct ReadyStep: View {
    let model: SummaryModelController
    let finish: (_ startListening: Bool) -> Void
    @State private var permission = MicrophonePermission.current

    var body: some View {
        StepLayout(symbol: "checkmark.circle", tint: HSColor.positive, title: "Hearing Sense is ready") {
            VStack(alignment: .leading, spacing: HSSpacing.m) {
                Point(symbol: "mic", title: "Start Listening turns the microphone on",
                      detail: "Stop Listening turns it off. Nothing runs in between.")
                Point(symbol: "button.vertical.left.press", title: "One press, without opening the app",
                      detail: "Settings in Hearing Sense shows how to put it on the Action Button.")
                if model.isActive || model.isRequested {
                    Point(symbol: "arrow.down.circle", title: "The summary model is still downloading",
                          detail: model.appleModelIsAvailable
                              ? "Until it is ready, summaries are written by Apple Intelligence."
                              : "Summaries are available when it is ready.")
                }
            }
            if permission != .granted {
                StatusLine(symbol: "mic.slash", color: HSColor.caution, text: "Microphone access is not allowed yet. Hearing Sense asks when you start listening.")
            }
        } actions: {
            if permission == .granted {
                PrimaryButton(title: "Start Listening", identifier: "onboarding.start") { finish(true) }
                SecondaryButton(title: "Not Now", identifier: "onboarding.done") { finish(false) }
            } else {
                PrimaryButton(title: "Done", identifier: "onboarding.done") { finish(false) }
            }
        }
    }
}
