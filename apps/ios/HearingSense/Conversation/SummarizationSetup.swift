import ConversationUnderstanding
import Foundation
import QwenRuntime

/// Builds the app's summarization engines (Window 9): Qwen3.5-4B first, Apple's on-device model
/// as the fallback. Nothing is downloaded here; Qwen is used when its checkpoint is installed
/// (see `QwenModelLocator` and docs/research/QWEN35_HEARING_SENSE_INTEGRATION.md). The checkpoint
/// is downloaded by `SummaryModelController` into the first place `QwenModelLocator` looks in on
/// an iPhone; the engine checks for it on every request, so no relaunch is needed afterwards.
enum SummarizationSetup {
    static var routingPolicy: SummarizationCoordinator.Policy {
        var policy = SummarizationCoordinator.Policy()
        #if DEBUG && targetEnvironment(simulator)
        // The Simulator reference backend runs on CPU; device/Mac Metal keeps 40 s.
        policy.primaryTimeout = 600
        #endif
        return policy
    }

    static var backendDescription: String { QwenSummarizationEngine.executionBackend }

    /// Launch arguments for tests (Debug builds): `--hs-engine apple` skips Qwen;
    /// `--hs-engine qwen-missing` points Qwen at a directory that does not exist, to exercise the fallback.
    static var forcedEngine: String? {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "--hs-engine"), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
        #else
        nil
        #endif
    }

    static func makeCoordinator() -> SummarizationCoordinator {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--hs-w9-ui-fixture") {
            return SummarizationCoordinator(primary: StabilityFixtureEngine(delay: 5), fallback: StabilityFixtureEngine(delay: 5))
        }
        #endif
        // Server summaries (opt-in, Settings > Summary Model): the server first, Apple's on-device
        // model as the fallback. The engine reads the switch on every request, so switching off
        // stops uploads at once; a new server setup takes effect at the next launch.
        // Not in the App Store build (docs/decisions.md, D3): there, nothing leaves the iPhone.
        #if DEBUG
        if forcedEngine == nil, let server = ServerSummarySettings.makeEngine() {
            return SummarizationCoordinator(primary: server, fallback: AppleFoundationSummarizationEngine(), policy: routingPolicy)
        }
        #endif
        var primary: (any SummarizationEngine)?
        switch forcedEngine {
        case "apple":
            primary = nil
        case "qwen-missing":
            primary = QwenSummarizationEngine(modelDirectory: URL(fileURLWithPath: "/nonexistent/hearing-sense-qwen"))
        default:
            // Not installed: the engine is still created, so that the fallback reason is recorded
            // ("qwen_model_not_installed") instead of silently using Apple's model.
            let directory = QwenModelLocator.locate() ?? QwenModelLocator.candidates().first
                ?? URL(fileURLWithPath: "/nonexistent/hearing-sense-qwen")
            // "Quote first" recap, with what a speaker says they will do kept as a fact about
            // "someone", and every line whose facts leave out a "not", a number, a day or an
            // "I'll" asked about once more (docs/DIARIZATION_V2_NOTES.md, 2026-12-20: Mac evidence
            // only; about 7 times the model time of the narrative recap on the Mac, not timed on
            // an iPhone. `.init(people: true)` is the faster variant without the second look).
            primary = QwenSummarizationEngine(modelDirectory: directory, recapStyle: .quoted, quotedOptions: .init(list: "people,gaps,settled"))
        }
        return SummarizationCoordinator(primary: primary, fallback: AppleFoundationSummarizationEngine(), policy: routingPolicy)
    }
}
