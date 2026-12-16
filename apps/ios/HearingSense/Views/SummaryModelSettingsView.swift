#if DEBUG
import ConversationUnderstanding
import SwiftUI

/// Where summaries are written: on this iPhone (default), or by a model behind an API — a cloud
/// model or one the user runs on their own Mac. Sending speech off the iPhone is only ever the
/// user's explicit choice here.
///
/// Debug builds only (docs/decisions.md, D3): the App Store build has no server summaries, so
/// that "nothing leaves the iPhone" holds without exceptions. Reached from
/// Settings > Summary Model > Server API.
struct ServerSummarySettingsView: View {
    @AppStorage(ServerSummarySettings.enabledKey) private var serverEnabled = false
    @AppStorage(ServerSummarySettings.formatKey) private var formatRaw = RemoteSummarizationEngine.APIFormat.openAICompatible.rawValue
    @AppStorage(ServerSummarySettings.baseURLKey) private var baseURL = ""
    @AppStorage(ServerSummarySettings.modelKey) private var model = ""
    @State private var apiKey = ServerSummarySettings.storedAPIKey() ?? ""
    @State private var testState: TestState = .idle

    private enum TestState: Equatable {
        case idle, running, passed
        case failed(String)
    }

    var body: some View {
        HSForm {
            Section {
                Picker("Summaries", selection: $serverEnabled) {
                    Text("On This iPhone").tag(false)
                    Text("Server API").tag(true)
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .accessibilityIdentifier("summaryModel.source")
            } footer: {
                Text(serverEnabled
                    ? "The transcript excerpt you ask to summarize is sent to the server below. Audio is never sent. "
                        + "If the server cannot answer, the summary is written on this iPhone."
                    : "Summaries are written on this iPhone. Nothing is sent anywhere.")
                    .hsFooter()
            }

            if serverEnabled {
                Section {
                    Picker("API Format", selection: $formatRaw) {
                        Text("OpenAI-compatible").tag(RemoteSummarizationEngine.APIFormat.openAICompatible.rawValue)
                        Text("Anthropic (Claude)").tag(RemoteSummarizationEngine.APIFormat.anthropicMessages.rawValue)
                    }
                    TextField("Server Address", text: $baseURL, prompt: Text(addressPlaceholder))
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("summaryModel.baseURL")
                    TextField("Model", text: $model, prompt: Text(modelPlaceholder))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("summaryModel.model")
                    SecureField("API Key", text: $apiKey, prompt: Text(isAnthropic ? "Required" : "Optional for a local server"))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { ServerSummarySettings.setAPIKey(apiKey) }
                        .onChange(of: apiKey) { _, value in ServerSummarySettings.setAPIKey(value) }
                } header: {
                    Text("Server")
                } footer: {
                    Text(isAnthropic
                        ? "Address up to /v1, for example https://api.anthropic.com/v1."
                        : "Address up to /v1. Works with Ollama, LM Studio, llama.cpp, vLLM, mlx_lm.server and most cloud APIs. "
                            + "On your own network, plain http is allowed, but the excerpt is then sent unencrypted over Wi-Fi.")
                        .hsFooter()
                }

                Section {
                    Button {
                        Task { await runTest() }
                    } label: {
                        HStack {
                            Text("Test Connection")
                            Spacer()
                            switch testState {
                            case .idle: EmptyView()
                            case .running: ProgressView()
                            case .passed: Image(systemName: "checkmark.circle.fill").foregroundStyle(HSColor.positive)
                            case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(HSColor.urgent)
                            }
                        }
                    }
                    .disabled(testState == .running || ServerSummarySettings.configuration == nil)
                } footer: {
                    Group {
                        if case .failed(let code) = testState {
                            Text("Failed: \(code)")
                        } else {
                            Text("Sends one short test sentence, no speech. A new server takes effect the next time Hearing Sense starts.")
                        }
                    }
                    .hsFooter()
                }
            }
        }
        .navigationTitle("Server API")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { ServerSummarySettings.setAPIKey(apiKey) }
    }

    private var isAnthropic: Bool { formatRaw == RemoteSummarizationEngine.APIFormat.anthropicMessages.rawValue }
    private var addressPlaceholder: String { isAnthropic ? "https://api.anthropic.com/v1" : "http://mac-mini.local:11434/v1" }
    private var modelPlaceholder: String { isAnthropic ? "claude-opus-5-5" : "qwen3:8b" }

    private func runTest() async {
        ServerSummarySettings.setAPIKey(apiKey)
        guard let configuration = ServerSummarySettings.configuration else { return }
        testState = .running
        let engine = RemoteSummarizationEngine(configuration: configuration, apiKey: ServerSummarySettings.storedAPIKey)
        if let failure = await engine.testConnection() {
            testState = .failed(failure)
        } else {
            testState = .passed
        }
    }
}
#endif
