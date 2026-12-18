import Foundation

/// How loud each diarized voice is in the analysed audio, and which voices are probably not part
/// of the conversation the listener is in (someone on the phone across the room, a neighbouring
/// table).
///
/// The cue is level relative to the loudest voice of the same stretch, never an absolute level:
/// the microphone's gain differs between devices, routes and moments, but voices recorded together
/// went through the same gain. A voice far from the phone arrives much quieter than the people
/// talking next to it.
public enum SpeakerPresence {
    public struct Level: Hashable, Sendable {
        public var speaker: Int
        /// Seconds in which only this voice talks (levels are measured there).
        public var soloSeconds: TimeInterval
        /// Level of that speech in dB relative to full scale (median over half-second pieces).
        public var decibels: Double
        /// `decibels` minus the reference voice's (the loudest voice with enough speech to be the
        /// reference): 0 for it, negative for quieter voices, positive for a louder voice that
        /// said too little to be the reference.
        public var relativeDecibels: Double
    }

    public struct Policy: Hashable, Sendable {
        /// A voice this much quieter than the loudest one is in the background. On one distant
        /// microphone (AMI table array, three rooms) the people of a conversation were within
        /// 4 dB of each other and a group mixed in 10 dB below them measured 5 to 7 dB below;
        /// 4 dB and less marked real participants (docs/DIARIZATION_V2_NOTES.md).
        public var backgroundMargin = 5.0
        /// A voice with less solo speech than this is not judged (it stays foreground).
        public var minimumSoloSeconds: TimeInterval = 2
        /// The reference level comes from the loudest voice with at least this share of all solo
        /// speech (and `minimumSoloSeconds`). One short loud sound (a cough near the phone, a
        /// door: 2.2 s of 140 s on the iPhone 17) must not make every real voice "background".
        /// A share, not a number of seconds: people talking under a background voice that never
        /// stops have little solo speech of their own. Where no voice has that share, the loudest
        /// judged voice is the reference.
        public var minimumReferenceShare = 0.05
        /// Length of the pieces whose levels are taken.
        public var pieceSeconds: TimeInterval = 0.5

        public init() {}

        public static let standard = Policy()
    }

    /// - Parameters:
    ///   - samples: the analysed audio, mono.
    ///   - turns: who spoke when, in seconds from the first sample.
    public static func levels(samples: [Float], sampleRate: Double, turns: [SpeakerTurn], policy: Policy = .standard) -> [Level] {
        guard sampleRate > 0, !samples.isEmpty else { return [] }
        var pieces: [Int: [Double]] = [:]
        var solo: [Int: TimeInterval] = [:]
        let pieceFrames = max(1, Int(policy.pieceSeconds * sampleRate))
        for stretch in SpeakerTurns.activity(turns) where stretch.speakers.count == 1 {
            guard let speaker = stretch.speakers.first else { continue }
            var from = max(0, Int(stretch.start * sampleRate))
            let to = min(samples.count, Int(stretch.end * sampleRate))
            guard to > from else { continue }
            solo[speaker, default: 0] += Double(to - from) / sampleRate
            while from < to {
                let end = min(to, from + pieceFrames)
                // A short tail is too little to measure.
                if end - from >= pieceFrames / 2 {
                    var energy = 0.0
                    for index in from ..< end { energy += Double(samples[index]) * Double(samples[index]) }
                    pieces[speaker, default: []].append(10 * log10(max(energy / Double(end - from), 1e-12)))
                }
                from = end
            }
        }
        var levels = pieces.compactMap { speaker, values -> Level? in
            guard !values.isEmpty else { return nil }
            // The upper quartile: pauses inside a turn pull the median down, speech peaks do not.
            let sorted = values.sorted()
            return Level(speaker: speaker, soloSeconds: solo[speaker] ?? 0, decibels: sorted[min(sorted.count - 1, sorted.count * 3 / 4)],
                         relativeDecibels: 0)
        }
        let total = levels.reduce(0) { $0 + $1.soloSeconds }
        let needed = max(policy.minimumSoloSeconds, policy.minimumReferenceShare * total)
        let candidates = levels.filter { $0.soloSeconds >= needed }
        let judged = levels.filter { $0.soloSeconds >= policy.minimumSoloSeconds }
        guard let loudest = (candidates.isEmpty ? (judged.isEmpty ? levels : judged) : candidates).map(\.decibels).max() else { return [] }
        for index in levels.indices { levels[index].relativeDecibels = levels[index].decibels - loudest }
        return levels.sorted { $0.speaker < $1.speaker }
    }

    /// The voices that are probably not in the listener's conversation. Never all of them: the
    /// reference voice is always foreground.
    public static func background(_ levels: [Level], policy: Policy = .standard) -> Set<Int> {
        Set(levels.filter { $0.soloSeconds >= policy.minimumSoloSeconds && $0.relativeDecibels <= -policy.backgroundMargin }.map(\.speaker))
    }
}
