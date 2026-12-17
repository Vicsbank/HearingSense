import Foundation

/// A stretch of time in which one speaker talks, as a diarizer reports it. Times are seconds from
/// the start of the audio that was analysed. Turns of different speakers may overlap (two people
/// talking at once).
public struct SpeakerTurn: Hashable, Sendable, Codable {
    /// 1, 2, … in the order the speakers are first heard (`SpeakerTurns.numbered`).
    public var speaker: Int
    public var start: TimeInterval
    public var end: TimeInterval

    public init(speaker: Int, start: TimeInterval, end: TimeInterval) {
        self.speaker = speaker
        self.start = start
        self.end = max(end, start)
    }

    public var duration: TimeInterval { end - start }
}

/// Finds who spoke when in a finished piece of audio. The app's implementation runs Core ML
/// models on the device (`SpeakerDiarizationRuntime`); tests use scripted turns.
///
/// It runs only for a summary the user asked for, never while listening.
public protocol SpeakerDiarizing: Sendable {
    /// Loads the models (from the app bundle; nothing is downloaded). Safe to call again.
    func prepare() async throws
    /// - Parameter samples: mono audio at `SpeakerDiarizationAudio.sampleRate`, -1 … 1.
    /// - Returns: turns in time order, speakers numbered from 1 by first appearance.
    func diarize(_ samples: [Float]) async throws -> [SpeakerTurn]
    /// Frees the models' memory.
    func release() async
}

public enum SpeakerDiarizationAudio {
    /// What the diarization models read.
    public static let sampleRate: Double = 16000
}

public enum SpeakerTurns {
    /// Turns sorted by start, with speakers renumbered 1, 2, … by first appearance. Turns shorter
    /// than `minimumDuration` and empty labels are dropped.
    public static func numbered<Label: Hashable>(_ turns: [(label: Label, start: TimeInterval, end: TimeInterval)],
                                                 minimumDuration: TimeInterval = 0) -> [SpeakerTurn]
    {
        var numbers: [Label: Int] = [:]
        var result: [SpeakerTurn] = []
        let ordered = turns.filter { $0.end - $0.start > minimumDuration && $0.start.isFinite && $0.end.isFinite }
            .sorted { ($0.start, $0.end) < ($1.start, $1.end) }
        for turn in ordered {
            let number = numbers[turn.label] ?? numbers.count + 1
            numbers[turn.label] = number
            result.append(SpeakerTurn(speaker: number, start: max(turn.start, 0), end: turn.end))
        }
        return result
    }

    /// The speakers that occur, ascending.
    public static func speakers(in turns: [SpeakerTurn]) -> [Int] {
        Set(turns.map(\.speaker)).sorted()
    }

    /// Seconds in which at least two different speakers talk at once.
    public static func overlapSeconds(_ turns: [SpeakerTurn]) -> TimeInterval {
        activity(turns).reduce(0) { $0 + ($1.speakers.count >= 2 ? $1.end - $1.start : 0) }
    }

    /// The timeline cut at every turn boundary: who is talking in each piece (pieces with nobody
    /// are left out).
    public static func activity(_ turns: [SpeakerTurn]) -> [(start: TimeInterval, end: TimeInterval, speakers: Set<Int>)] {
        let cuts = Set(turns.flatMap { [$0.start, $0.end] }).sorted()
        var pieces: [(start: TimeInterval, end: TimeInterval, speakers: Set<Int>)] = []
        for (start, end) in zip(cuts, cuts.dropFirst()) where end > start {
            let active = Set(turns.filter { $0.start < end && $0.end > start }.map(\.speaker))
            if !active.isEmpty { pieces.append((start, end, active)) }
        }
        return pieces
    }
}
