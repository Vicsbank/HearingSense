import Foundation

/// Diarization error rate of a hypothesis against reference turns: the standard measure, with no
/// forgiveness collar and with overlapping talk scored (every reference speaker of an overlap has
/// to be found). For evaluation on audio whose turns are known; not used by the product.
///
/// DER = (missed + false alarm + confusion) / reference speech, all in speaker-seconds, under the
/// one-to-one mapping of hypothesis speakers to reference speakers that gives the most agreement.
public struct DiarizationScore: Hashable, Sendable {
    /// Reference speaker-seconds (a second with two speakers counts twice).
    public var referenceSpeech: TimeInterval
    public var missed: TimeInterval
    public var falseAlarm: TimeInterval
    public var confusion: TimeInterval
    /// Hypothesis speaker → reference speaker of the best mapping.
    public var mapping: [Int: Int]

    public var errorRate: Double { referenceSpeech > 0 ? (missed + falseAlarm + confusion) / referenceSpeech : 0 }

    public static func score(hypothesis: [SpeakerTurn], reference: [SpeakerTurn]) -> DiarizationScore {
        // Both timelines cut at every boundary of either.
        let tagged = reference.map { SpeakerTurn(speaker: $0.speaker * 2, start: $0.start, end: $0.end) }
            + hypothesis.map { SpeakerTurn(speaker: $0.speaker * 2 + 1, start: $0.start, end: $0.end) }
        var pieces: [(length: TimeInterval, reference: Set<Int>, hypothesis: Set<Int>)] = []
        for piece in SpeakerTurns.activity(tagged) {
            pieces.append((piece.end - piece.start, Set(piece.speakers.filter { $0 % 2 == 0 }.map { $0 / 2 }),
                           Set(piece.speakers.filter { $0 % 2 == 1 }.map { $0 / 2 })))
        }
        // Seconds each hypothesis speaker shares with each reference speaker.
        var shared: [Int: [Int: TimeInterval]] = [:]
        for piece in pieces {
            for speaker in piece.hypothesis {
                for other in piece.reference { shared[speaker, default: [:]][other, default: 0] += piece.length }
            }
        }
        let mapping = bestMapping(hypothesis: SpeakerTurns.speakers(in: hypothesis), reference: SpeakerTurns.speakers(in: reference),
                                  shared: shared)
        var score = DiarizationScore(referenceSpeech: 0, missed: 0, falseAlarm: 0, confusion: 0, mapping: mapping)
        for piece in pieces {
            let references = piece.reference.count, hypotheses = piece.hypothesis.count
            let correct = piece.hypothesis.count(where: { mapping[$0].map(piece.reference.contains) ?? false })
            score.referenceSpeech += Double(references) * piece.length
            score.missed += Double(max(references - hypotheses, 0)) * piece.length
            score.falseAlarm += Double(max(hypotheses - references, 0)) * piece.length
            score.confusion += Double(min(references, hypotheses) - correct) * piece.length
        }
        return score
    }

    /// The one-to-one mapping with the most shared seconds. Exhaustive for the few speakers a
    /// conversation has (each hypothesis speaker tries every free reference speaker or none);
    /// beyond eight speakers a greedy choice.
    private static func bestMapping(hypothesis: [Int], reference: [Int], shared: [Int: [Int: TimeInterval]]) -> [Int: Int] {
        guard hypothesis.count <= 8, reference.count <= 8 else {
            var mapping: [Int: Int] = [:]
            var taken: Set<Int> = []
            let pairs = shared.flatMap { speaker, others in others.map { (speaker, $0.key, $0.value) } }.sorted { $0.2 > $1.2 }
            for (speaker, other, _) in pairs where mapping[speaker] == nil && !taken.contains(other) {
                mapping[speaker] = other
                taken.insert(other)
            }
            return mapping
        }
        var best: (seconds: TimeInterval, mapping: [Int: Int]) = (-1, [:])
        var current: [Int: Int] = [:]
        var taken: Set<Int> = []
        func search(_ index: Int, _ seconds: TimeInterval) {
            guard index < hypothesis.count else {
                if seconds > best.seconds { best = (seconds, current) }
                return
            }
            let speaker = hypothesis[index]
            for other in reference where !taken.contains(other) {
                guard let gain = shared[speaker]?[other], gain > 0 else { continue }
                current[speaker] = other
                taken.insert(other)
                search(index + 1, seconds + gain)
                current[speaker] = nil
                taken.remove(other)
            }
            search(index + 1, seconds)
        }
        search(0, 0)
        return best.mapping
    }
}
