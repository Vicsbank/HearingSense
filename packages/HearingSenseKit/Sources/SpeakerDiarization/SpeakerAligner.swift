import Foundation

/// Rules for giving a transcribed utterance to a speaker.
public struct SpeakerAlignmentPolicy: Hashable, Sendable {
    /// The speaker must talk for at least this share of the utterance's time (the recognizer's
    /// times include pauses, so this is well below 1).
    public var minimumCoverage = 0.3
    /// … and for at least this share of all the talking heard in it. Below it the utterance holds
    /// a change of speaker or two people talking over each other, and nobody is named.
    public var minimumDominance = 0.7
    /// The recognizer's start and end are widened by this much before turns are looked up.
    public var padding: TimeInterval = 0.15
    /// With word times: the leading speaker must have at least this share of the utterance's
    /// words in which somebody was heard (words said while two people talk count for nobody).
    public var minimumWordShare = 0.4

    public init() {}

    public static let standard = SpeakerAlignmentPolicy()
}

/// The speaker of one utterance, or why none is named.
public struct SpeakerAssignment: Hashable, Sendable {
    public enum Outcome: String, Hashable, Sendable, Codable {
        case assigned
        /// The diarizer heard nobody talk during the utterance (or there was no audio for it).
        case noSpeakerHeard = "no_speaker_heard"
        /// Several speakers talk in it and none clearly leads: a change of speaker inside the
        /// utterance, or people talking at once.
        case mixedSpeakers = "mixed_speakers"
    }

    public var speaker: Int?
    public var outcome: Outcome
    /// Share of the talking in the utterance that is the leading speaker's (0 when nobody talks).
    public var dominance: Double
    /// Seconds of the utterance in which two or more speakers talk at once.
    public var overlapSeconds: TimeInterval

    public init(speaker: Int?, outcome: Outcome, dominance: Double, overlapSeconds: TimeInterval) {
        self.speaker = speaker
        self.outcome = outcome
        self.dominance = dominance
        self.overlapSeconds = overlapSeconds
    }
}

/// Joins "who spoke when" with "what was said when": each utterance goes to the speaker who talks
/// through most of it. Deterministic and fail closed: when the audio does not clearly show one
/// speaker, the utterance stays without one, and the summary then says nothing about who said it.
public enum SpeakerAligner {
    /// - Parameters:
    ///   - utterances: start and end of each utterance, in the turns' time (seconds from the
    ///     start of the analysed audio).
    ///   - words: per utterance, start and end of each of its words in the same time (an
    ///     utterance without word times, or `words` shorter than `utterances`: the utterance is
    ///     judged as a whole).
    public static func assign(utterances: [(start: TimeInterval, end: TimeInterval)],
                              words: [[(start: TimeInterval, end: TimeInterval)]] = [], turns: [SpeakerTurn],
                              policy: SpeakerAlignmentPolicy = .standard) -> [SpeakerAssignment]
    {
        utterances.enumerated().map { index, utterance in
            let spoken = index < words.count ? words[index] : []
            return spoken.isEmpty ? assign(start: utterance.start, end: utterance.end, turns: turns, policy: policy)
                : assign(words: spoken, turns: turns, policy: policy)
        }
    }

    /// Word by word: each word goes to the speaker who clearly talks through it (the rule of a
    /// whole utterance, without padding), and the utterance to the speaker with most of its words.
    /// A long sentence that somebody talks over for a moment keeps its speaker; a sentence said
    /// entirely while another person talks, or split evenly between two voices, gets none.
    static func assign(words: [(start: TimeInterval, end: TimeInterval)], turns: [SpeakerTurn], policy: SpeakerAlignmentPolicy)
        -> SpeakerAssignment
    {
        var word = policy
        word.padding = 0
        var votes: [Int: Int] = [:]
        var heard = 0
        var overlap: TimeInterval = 0
        for span in words {
            let one = assign(start: span.start, end: span.end, turns: turns, policy: word)
            overlap += one.overlapSeconds
            if one.outcome != .noSpeakerHeard { heard += 1 }
            if let speaker = one.speaker { votes[speaker, default: 0] += 1 }
        }
        guard heard > 0 else { return SpeakerAssignment(speaker: nil, outcome: .noSpeakerHeard, dominance: 0, overlapSeconds: 0) }
        let ranked = votes.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        guard let leader = ranked.first else {
            return SpeakerAssignment(speaker: nil, outcome: .mixedSpeakers, dominance: 0, overlapSeconds: overlap)
        }
        let dominance = Double(leader.value) / Double(votes.values.reduce(0, +))
        guard dominance >= policy.minimumDominance, Double(leader.value) / Double(heard) >= policy.minimumWordShare,
              ranked.count == 1 || ranked[1].value < leader.value
        else { return SpeakerAssignment(speaker: nil, outcome: .mixedSpeakers, dominance: dominance, overlapSeconds: overlap) }
        return SpeakerAssignment(speaker: leader.key, outcome: .assigned, dominance: dominance, overlapSeconds: overlap)
    }

    /// A run of an utterance's words said by one speaker.
    public struct Piece: Hashable, Sendable {
        public var words: Range<Int>
        public var speaker: Int

        public init(words: Range<Int>, speaker: Int) {
            self.words = words
            self.speaker = speaker
        }
    }

    /// Where the speaker changes inside an utterance: the recognizer does not end an utterance
    /// when another person takes over, so one "sentence" can hold an answer and its question.
    ///
    /// Each word goes to the speaker who clearly talks through it. Words without one join the
    /// run before them, a run of fewer than `minimumRun` words joins its longer neighbour, and
    /// the utterance is cut only when two or more runs remain and each is clearly its speaker's.
    /// - Returns: the pieces in order, covering all words; empty when the utterance is not cut
    ///   (one speaker, or nothing clear enough: the whole-utterance rule then decides).
    public static func pieces(words: [(start: TimeInterval, end: TimeInterval)], turns: [SpeakerTurn],
                              policy: SpeakerAlignmentPolicy = .standard, minimumRun: Int = 3, minimumShare: Double = 0.6) -> [Piece]
    {
        guard words.count >= 2 * minimumRun else { return [] }
        var word = policy
        word.padding = 0
        let voted = words.map { assign(start: $0.start, end: $0.end, turns: turns, policy: word).speaker }
        guard Set(voted.compactMap { $0 }).count >= 2 else { return [] }
        // Words without a speaker take the one before them (the first ones, the one after).
        var filled = voted
        var last: Int?
        for index in filled.indices { if let speaker = filled[index] { last = speaker } else { filled[index] = last } }
        last = nil
        for index in filled.indices.reversed() { if let speaker = filled[index] { last = speaker } else { filled[index] = last } }
        var runs: [Piece] = []
        for (index, speaker) in filled.enumerated() {
            guard let speaker else { return [] }
            if let run = runs.last, run.speaker == speaker { runs[runs.count - 1].words = run.words.lowerBound ..< index + 1 }
            else { runs.append(Piece(words: index ..< index + 1, speaker: speaker)) }
        }
        // The shortest run below the minimum joins its longer neighbour, until none is left.
        while runs.count > 1, let shortest = runs.indices.min(by: { runs[$0].words.count < runs[$1].words.count }),
              runs[shortest].words.count < minimumRun
        {
            let before = shortest > 0 ? shortest - 1 : nil, after = shortest + 1 < runs.count ? shortest + 1 : nil
            let target = [before, after].compactMap { $0 }.max { runs[$0].words.count < runs[$1].words.count }!
            let lower = min(runs[shortest].words.lowerBound, runs[target].words.lowerBound)
            let upper = max(runs[shortest].words.upperBound, runs[target].words.upperBound)
            runs[target].words = lower ..< upper
            runs.remove(at: shortest)
            // Neighbours of one speaker become one run.
            var joined: [Piece] = []
            for run in runs {
                if let previous = joined.last, previous.speaker == run.speaker {
                    joined[joined.count - 1].words = previous.words.lowerBound ..< run.words.upperBound
                } else { joined.append(run) }
            }
            runs = joined
        }
        guard runs.count >= 2 else { return [] }
        // Each piece must be clearly its speaker's: enough of its words were heard as theirs.
        for run in runs {
            let own = voted[run.words].count(where: { $0 == run.speaker })
            guard own >= minimumRun, Double(own) >= minimumShare * Double(run.words.count) else { return [] }
        }
        return runs
    }

    static func assign(start: TimeInterval, end: TimeInterval, turns: [SpeakerTurn], policy: SpeakerAlignmentPolicy)
        -> SpeakerAssignment
    {
        let from = start - policy.padding
        let to = max(end, start) + policy.padding
        let clipped = turns.compactMap { turn -> SpeakerTurn? in
            let lower = max(turn.start, from), upper = min(turn.end, to)
            return upper > lower ? SpeakerTurn(speaker: turn.speaker, start: lower, end: upper) : nil
        }
        guard !clipped.isEmpty else {
            return SpeakerAssignment(speaker: nil, outcome: .noSpeakerHeard, dominance: 0, overlapSeconds: 0)
        }
        // Seconds per speaker (a speaker's own turns never count twice) and seconds of overlap.
        var seconds: [Int: TimeInterval] = [:]
        var overlap: TimeInterval = 0
        for piece in SpeakerTurns.activity(clipped) {
            let length = piece.end - piece.start
            for speaker in piece.speakers { seconds[speaker, default: 0] += length }
            if piece.speakers.count >= 2 { overlap += length }
        }
        let total = seconds.values.reduce(0, +)
        // The leader; ties go to nobody.
        let ranked = seconds.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        guard let leader = ranked.first, total > 0 else {
            return SpeakerAssignment(speaker: nil, outcome: .noSpeakerHeard, dominance: 0, overlapSeconds: 0)
        }
        let dominance = leader.value / total
        let coverage = leader.value / max(to - from, .leastNonzeroMagnitude)
        guard coverage >= policy.minimumCoverage else {
            return SpeakerAssignment(speaker: nil, outcome: ranked.count > 1 ? .mixedSpeakers : .noSpeakerHeard,
                                     dominance: dominance, overlapSeconds: overlap)
        }
        guard dominance >= policy.minimumDominance, ranked.count == 1 || ranked[1].value < leader.value else {
            return SpeakerAssignment(speaker: nil, outcome: .mixedSpeakers, dominance: dominance, overlapSeconds: overlap)
        }
        return SpeakerAssignment(speaker: leader.key, outcome: .assigned, dominance: dominance, overlapSeconds: overlap)
    }
}

/// Keeps speaker numbers the same from one analysis of a conversation to the next.
///
/// While a conversation is followed, each update analyses the audio still in memory again. The
/// diarizer numbers the speakers of every run on its own, so the new run's speakers are matched to
/// the earlier run's by the time both runs cover: the same voice talks at the same moments.
public enum SpeakerContinuity {
    /// - Parameters:
    ///   - turns: the new run, on the same clock as `earlier` (seconds from one reference date).
    ///   - earlier: turns already numbered for this conversation.
    ///   - minimumShared: a new speaker is matched only when it shares at least this many seconds
    ///     with an earlier speaker, and more than with any other.
    /// - Returns: `turns` renumbered: matched speakers get their earlier number, the others the
    ///   next free numbers (in order of appearance).
    public static func renumbered(_ turns: [SpeakerTurn], matching earlier: [SpeakerTurn], minimumShared: TimeInterval = 1.5)
        -> [SpeakerTurn]
    {
        guard !earlier.isEmpty else { return turns }
        var shared: [Int: [Int: TimeInterval]] = [:]
        for new in turns {
            for old in earlier {
                let length = min(new.end, old.end) - max(new.start, old.start)
                if length > 0 { shared[new.speaker, default: [:]][old.speaker, default: 0] += length }
            }
        }
        // Best pairs first; each earlier and each new speaker is used once.
        let pairs = shared.flatMap { new, olds in olds.map { (new: new, old: $0.key, seconds: $0.value) } }
            .filter { $0.seconds >= minimumShared }
            .sorted { $0.seconds != $1.seconds ? $0.seconds > $1.seconds : ($0.new, $0.old) < ($1.new, $1.old) }
        var mapping: [Int: Int] = [:]
        var taken: Set<Int> = []
        for pair in pairs where mapping[pair.new] == nil && !taken.contains(pair.old) {
            // Ambiguous: the new speaker shares nearly as much time with another earlier speaker.
            let rival = shared[pair.new]?.filter { $0.key != pair.old }.values.max() ?? 0
            guard rival < pair.seconds * 0.6 else { continue }
            mapping[pair.new] = pair.old
            taken.insert(pair.old)
        }
        var next = (earlier.map(\.speaker).max() ?? 0) + 1
        for speaker in turns.sorted(by: { $0.start < $1.start }).map(\.speaker) where mapping[speaker] == nil {
            mapping[speaker] = next
            next += 1
        }
        return turns.map { SpeakerTurn(speaker: mapping[$0.speaker] ?? $0.speaker, start: $0.start, end: $0.end) }
    }
}
