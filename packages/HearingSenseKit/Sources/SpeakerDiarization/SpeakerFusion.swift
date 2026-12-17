import Foundation

/// Two diarizers on the same audio, joined: the primary one decides who is who, the secondary one
/// fills in speech the primary one did not report.
///
/// Meant for a primary diarizer that rarely confuses voices but misses speech (Sortformer) and a
/// secondary one that reports nearly all speech but merges similar voices (the pyannote
/// pipeline). A secondary voice is tied to the primary speaker it talks at the same time as;
/// where the primary one hears nobody, the secondary voice's speech is added under that
/// speaker. A secondary voice that talks with two primary speakers alike (merged voices) fills
/// nothing: it cannot say which of them it is.
public enum SpeakerFusion {
    public struct Policy: Hashable, Sendable {
        /// A secondary voice is tied to a primary speaker when they share at least this many seconds…
        public var minimumShared: TimeInterval = 2
        /// … and it shares at most this share of that with any other primary speaker.
        public var maximumRivalShare = 0.5
        /// Added pieces shorter than this are dropped.
        public var minimumPiece: TimeInterval = 0.25
        /// A secondary voice the primary diarizer never heard (it shares less than `minimumShared`
        /// with every primary speaker) becomes a speaker of its own when it talks this long.
        /// nil: never.
        public var newSpeakerSeconds: TimeInterval? = 4

        public init() {}

        public static let standard = Policy()
    }

    public struct Result: Hashable, Sendable {
        public var turns: [SpeakerTurn]
        /// Seconds of speech added from the secondary diarizer.
        public var addedSeconds: TimeInterval
        /// Secondary voices tied to a primary speaker / left out as ambiguous / added as new speakers.
        public var tied: Int
        public var ambiguous: Int
        public var added: Int
    }

    public static func fuse(primary: [SpeakerTurn], secondary: [SpeakerTurn], policy: Policy = .standard) -> Result {
        guard !secondary.isEmpty else { return Result(turns: primary, addedSeconds: 0, tied: 0, ambiguous: 0, added: 0) }
        var shared: [Int: [Int: TimeInterval]] = [:]
        var total: [Int: TimeInterval] = [:]
        for voice in secondary {
            total[voice.speaker, default: 0] += voice.end - voice.start
            for speaker in primary {
                let length = min(voice.end, speaker.end) - max(voice.start, speaker.start)
                if length > 0 { shared[voice.speaker, default: [:]][speaker.speaker, default: 0] += length }
            }
        }
        var mapping: [Int: Int] = [:]
        var ambiguous = 0, added = 0
        var next = (primary.map(\.speaker).max() ?? 0) + 1
        for voice in total.keys.sorted() {
            let ranked = (shared[voice] ?? [:]).sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            if let best = ranked.first, best.value >= policy.minimumShared {
                let rival = ranked.count > 1 ? ranked[1].value : 0
                if rival <= policy.maximumRivalShare * best.value { mapping[voice] = best.key } else { ambiguous += 1 }
            } else if let minimum = policy.newSpeakerSeconds, (total[voice] ?? 0) >= minimum {
                mapping[voice] = next
                next += 1
                added += 1
            }
        }
        let tied = mapping.count - added
        // Where the primary diarizer hears nobody, the tied secondary voices speak.
        let marked = primary.map { SpeakerTurn(speaker: -1, start: $0.start, end: $0.end) }
            + secondary.compactMap { turn in mapping[turn.speaker].map { SpeakerTurn(speaker: $0, start: turn.start, end: turn.end) } }
        var extra: [SpeakerTurn] = []
        for piece in SpeakerTurns.activity(marked) where !piece.speakers.contains(-1) {
            for speaker in piece.speakers.sorted() {
                if let last = extra.lastIndex(where: { $0.speaker == speaker }), abs(extra[last].end - piece.start) < 1e-9 {
                    extra[last].end = piece.end
                } else {
                    extra.append(SpeakerTurn(speaker: speaker, start: piece.start, end: piece.end))
                }
            }
        }
        extra = extra.filter { $0.end - $0.start >= policy.minimumPiece }
        let turns = (primary + extra).sorted { $0.start != $1.start ? $0.start < $1.start : $0.speaker < $1.speaker }
        return Result(turns: turns, addedSeconds: extra.reduce(0) { $0 + $1.end - $1.start }, tied: tied, ambiguous: ambiguous, added: added)
    }
}
