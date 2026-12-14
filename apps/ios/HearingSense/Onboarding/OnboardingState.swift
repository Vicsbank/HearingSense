import Foundation
import Observation

/// Whether the first-launch guide still has to be shown.
@MainActor
@Observable
final class OnboardingState {
    static let shared = OnboardingState()

    private static let completedKey = "hs.onboarding.completed"
    private(set) var isNeeded: Bool

    private init() {
        var needed = !UserDefaults.standard.bool(forKey: Self.completedKey)
        #if DEBUG
        // Device tests, self-tests and UI tests start the app with `--hs-…` arguments and expect
        // the app itself. `--hs-onboarding [step]` shows the guide whatever is stored.
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains(where: { $0.hasPrefix("--hs-") }) { needed = false }
        if arguments.contains("--hs-onboarding") { needed = true }
        #endif
        isNeeded = needed
    }

    func complete() {
        UserDefaults.standard.set(true, forKey: Self.completedKey)
        isNeeded = false
    }

    #if DEBUG
    /// `--hs-onboarding <step>`: the step to open first (screenshots, UI tests).
    static var requestedStep: String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "--hs-onboarding"), arguments.indices.contains(index + 1),
              !arguments[index + 1].hasPrefix("-") else { return nil }
        return arguments[index + 1]
    }
    #endif
}
