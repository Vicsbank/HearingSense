import Foundation
import SpeakerDiarization

/// Two diarizers run one after the other on the same audio and joined by `SpeakerFusion`:
/// `primary` decides who is who, `secondary` fills in speech the primary one did not report.
public actor FusedSpeakerDiarizer: SpeakerDiarizing {
    private let primary: any SpeakerDiarizing
    private let secondary: any SpeakerDiarizing
    private let policy: SpeakerFusion.Policy
    /// Counts of the last run (no audio, no text).
    public private(set) var lastSummary = ""

    public init(primary: any SpeakerDiarizing, secondary: any SpeakerDiarizing, policy: SpeakerFusion.Policy = .standard) {
        self.primary = primary
        self.secondary = secondary
        self.policy = policy
    }

    /// Only the primary models: the two sets are never held at once (together they took about
    /// 1 GB on an iPhone 17), and a load after the first one of a launch takes a fraction of a second.
    public func prepare() async throws {
        try await primary.prepare()
    }

    public func diarize(_ samples: [Float]) async throws -> [SpeakerTurn] {
        let first = try await primary.diarize(samples)
        await primary.release()
        try Task.checkCancellation()
        // Without the secondary diarizer the primary result stands.
        guard let second = try? await secondary.diarize(samples) else { return first }
        await secondary.release()
        let result = SpeakerFusion.fuse(primary: first, secondary: second, policy: policy)
        lastSummary = String(format: "fusion: %.1f s added, %d voice(s) tied, %d ambiguous, %d new", result.addedSeconds, result.tied,
                             result.ambiguous, result.added)
        return result.turns
    }

    public func release() async {
        await primary.release()
        await secondary.release()
    }
}
