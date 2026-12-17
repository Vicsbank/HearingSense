import Foundation

/// Recognizing the listener's own voice in a diarized stretch, from a short recording of it.
///
/// The enrollment recording is put in front of the audio (with a pause between) and the two are
/// diarized as one piece: the voice the diarizer hears in the enrollment part is the listener's
/// in the rest too. This needs no voice-print model of its own and works with any diarizer; the
/// diarizer's own clustering decides whether a voice of the conversation is the enrolled one.
public enum EnrolledVoice {
    public struct Result: Sendable, Equatable {
        /// The turns of the audio itself (the enrollment part removed), numbered by first
        /// appearance in it.
        public var turns: [SpeakerTurn]
        /// The listener's voice among `turns`. nil: the enrollment part did not clearly hold one
        /// voice, or that voice does not talk in the audio.
        public var listener: Int?
    }

    /// Seconds of silence between the enrollment recording and the audio.
    public static let gapSeconds: TimeInterval = 1.5
    /// The enrollment voice must fill at least this share of the talking heard in the enrollment
    /// part, and at least this many seconds.
    public static let minimumShare = 0.8
    public static let minimumSeconds: TimeInterval = 3

    /// - Parameters:
    ///   - samples: the audio, mono at `SpeakerDiarizationAudio.sampleRate`.
    ///   - enrollment: the listener's recording at the same rate (empty: plain diarization).
    public static func diarize(_ samples: [Float], enrollment: [Float], diarizer: any SpeakerDiarizing) async throws -> Result {
        guard !enrollment.isEmpty else { return Result(turns: try await diarizer.diarize(samples), listener: nil) }
        let rate = SpeakerDiarizationAudio.sampleRate
        let gap = [Float](repeating: 0, count: Int(gapSeconds * rate))
        let joined = try await diarizer.diarize(enrollment + gap + samples)
        return split(joined, enrollmentSeconds: Double(enrollment.count) / rate)
    }

    /// The joined timeline cut into the listener's voice and the audio's own turns.
    static func split(_ joined: [SpeakerTurn], enrollmentSeconds: TimeInterval) -> Result {
        let offset = enrollmentSeconds + gapSeconds
        var heard: [Int: TimeInterval] = [:]
        for turn in joined {
            let length = min(turn.end, enrollmentSeconds) - max(turn.start, 0)
            if length > 0 { heard[turn.speaker, default: 0] += length }
        }
        let total = heard.values.reduce(0, +)
        let leader = heard.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }
        let enrolled = leader.flatMap { $0.value >= minimumSeconds && $0.value >= minimumShare * total ? $0.key : nil }
        // The audio's own turns, renumbered by first appearance (the enrolled voice keeps its identity).
        let own = joined.compactMap { turn -> (label: Int, start: TimeInterval, end: TimeInterval)? in
            let start = max(turn.start - offset, 0), end = turn.end - offset
            return end > start ? (label: turn.speaker, start: start, end: end) : nil
        }.sorted { $0.start != $1.start ? $0.start < $1.start : $0.label < $1.label }
        var numbers: [Int: Int] = [:]
        for turn in own where numbers[turn.label] == nil { numbers[turn.label] = numbers.count + 1 }
        let turns = own.map { SpeakerTurn(speaker: numbers[$0.label] ?? 0, start: $0.start, end: $0.end) }
        return Result(turns: turns, listener: enrolled.flatMap { numbers[$0] })
    }
}
