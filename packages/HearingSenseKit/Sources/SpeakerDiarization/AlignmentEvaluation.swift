import Foundation

/// For evaluation on audio whose speakers are known; not used by the product.
public enum AlignmentEvaluation {
    /// One line of a test script: who says it and when.
    public struct ScriptLine: Hashable, Sendable {
        public var speaker: Int
        public var start: TimeInterval
        public var end: TimeInterval
        public var text: String

        public init(speaker: Int, start: TimeInterval, end: TimeInterval, text: String) {
            self.speaker = speaker
            self.start = start
            self.end = end
            self.text = text
        }
    }

    /// How the utterances of a script came out of the alignment.
    public struct Tally: Hashable, Sendable {
        public var utterances = 0
        public var right = 0
        public var wrong = 0
        public var mixed = 0
        public var silent = 0
        /// Utterances said while another line of the script is being said.
        public var overlapped = 0
        public var overlappedRight = 0
        public var overlappedWrong = 0

        public var unassigned: Int { mixed + silent }
        public var overlappedUnassigned: Int { overlapped - overlappedRight - overlappedWrong }

        public var text: String {
            "utterances \(utterances): right speaker \(right), wrong speaker \(wrong), left without a speaker \(unassigned)"
                + " (\(mixed) mixed, \(silent) no voice); of \(overlapped) that overlap another: right \(overlappedRight), "
                + "wrong \(overlappedWrong), without \(overlappedUnassigned)"
        }
    }

    /// Word times for a script that only has the times of whole lines: the line's time is shared
    /// out by the length of its words. An approximation (a real recognizer reports word times).
    public static func spreadWords(of line: ScriptLine) -> [(start: TimeInterval, end: TimeInterval)] {
        let words = line.text.split(whereSeparator: \.isWhitespace)
        let total = words.reduce(0) { $0 + $1.count }
        guard total > 0, line.end > line.start else { return [] }
        var position = line.start
        return words.map { word in
            let length = (line.end - line.start) * Double(word.count) / Double(total)
            defer { position += length }
            return (start: position, end: position + length)
        }
    }

    /// Script lines joined as a recognizer would hear them: it does not end an utterance when
    /// another person takes over without a pause. Each word keeps its true speaker.
    public struct JoinedLine: Sendable {
        public var words: [(start: TimeInterval, end: TimeInterval)] = []
        public var speakers: [Int] = []
        public var start: TimeInterval { words.first?.start ?? 0 }
        public var end: TimeInterval { words.last?.end ?? 0 }
        public var hasChange: Bool { Set(speakers).count > 1 }
    }

    /// Consecutive lines whose pause is at most `maximumGap` become one utterance (at most
    /// `maximumLines` lines; a line that starts before the one before it ends is not joined).
    public static func joined(_ script: [ScriptLine], maximumGap: TimeInterval, maximumLines: Int = 3) -> [JoinedLine] {
        var all: [JoinedLine] = []
        var count = 0
        var lastEnd = -TimeInterval.infinity
        for line in script.sorted(by: { $0.start < $1.start }) {
            let words = spreadWords(of: line)
            guard !words.isEmpty else { continue }
            let gap = line.start - lastEnd
            if !all.isEmpty, count < maximumLines, gap >= 0, gap <= maximumGap {
                all[all.count - 1].words += words
                all[all.count - 1].speakers += [Int](repeating: line.speaker, count: words.count)
                count += 1
            } else {
                all.append(JoinedLine(words: words, speakers: [Int](repeating: line.speaker, count: words.count)))
                count = 1
            }
            lastEnd = line.end
        }
        return all
    }

    /// Words given to the right speaker, to a wrong one, and to nobody.
    public struct WordTally: Hashable, Sendable {
        public var right = 0, wrong = 0, none = 0
        public var text: String { "words \(right + wrong + none): right \(right), wrong \(wrong), without a speaker \(none)" }
    }

    /// - Parameter cut: with the cuts of `SpeakerAligner.pieces`, or every utterance as a whole.
    public static func wordTally(_ lines: [JoinedLine], turns: [SpeakerTurn], mapping: [Int: Int], cut: Bool,
                                 policy: SpeakerAlignmentPolicy = .standard) -> WordTally
    {
        var tally = WordTally()
        for line in lines {
            var given = [Int?](repeating: nil, count: line.words.count)
            let pieces = cut ? SpeakerAligner.pieces(words: line.words, turns: turns, policy: policy) : []
            if pieces.isEmpty {
                let whole = SpeakerAligner.assign(words: line.words, turns: turns, policy: policy).speaker
                given = [Int?](repeating: whole, count: line.words.count)
            } else {
                for piece in pieces { for index in piece.words { given[index] = piece.speaker } }
            }
            for (speaker, truth) in zip(given, line.speakers) {
                if let speaker { if mapping[speaker] == truth { tally.right += 1 } else { tally.wrong += 1 } } else { tally.none += 1 }
            }
        }
        return tally
    }

    /// - Parameter mapping: hypothesis speaker → script speaker (`DiarizationScore.mapping`).
    public static func tally(_ assignments: [SpeakerAssignment], script: [ScriptLine], mapping: [Int: Int]) -> Tally {
        var tally = Tally()
        for (index, assignment) in assignments.enumerated() where index < script.count {
            let line = script[index]
            let isOverlapped = script.enumerated().contains { $0.offset != index && $0.element.start < line.end && line.start < $0.element.end }
            tally.utterances += 1
            if isOverlapped { tally.overlapped += 1 }
            switch assignment.outcome {
            case .assigned:
                let isRight = assignment.speaker.flatMap { mapping[$0] } == line.speaker
                if isRight { tally.right += 1 } else { tally.wrong += 1 }
                if isOverlapped { if isRight { tally.overlappedRight += 1 } else { tally.overlappedWrong += 1 } }
            case .mixedSpeakers: tally.mixed += 1
            case .noSpeakerHeard: tally.silent += 1
            }
        }
        return tally
    }

    /// For recordings without a transcript: every reference turn of a second or more stands for
    /// an utterance. Turns of `background` speakers count only where the other speakers are
    /// silent for most of the turn (under the conversation's speech nobody would hear them).
    public static func turnLines(reference: [SpeakerTurn], background: Set<Int> = []) -> [ScriptLine] {
        let front = reference.filter { !background.contains($0.speaker) }
        return reference.filter { turn in
            guard turn.end - turn.start >= 1 else { return false }
            guard background.contains(turn.speaker) else { return true }
            let covered = SpeakerTurns.activity(front.compactMap { other -> SpeakerTurn? in
                let lower = max(other.start, turn.start), upper = min(other.end, turn.end)
                return upper > lower ? SpeakerTurn(speaker: 0, start: lower, end: upper) : nil
            }).reduce(0) { $0 + $1.end - $1.start }
            return covered <= 0.3 * (turn.end - turn.start)
        }.map { ScriptLine(speaker: $0.speaker, start: $0.start, end: $0.end, text: "") }
    }

    /// A "word" every `step` seconds of a line.
    public static func evenWords(of line: ScriptLine, step: TimeInterval = 0.3) -> [(start: TimeInterval, end: TimeInterval)] {
        stride(from: line.start, to: line.end, by: step).map { (start: $0, end: min($0 + step, line.end)) }
    }

    /// What the diarizer reports while only background speakers talk and while only the
    /// conversation talks, in seconds.
    public struct BackgroundTime: Hashable, Sendable {
        /// Only background speakers talk.
        public var backgroundOnly: TimeInterval = 0
        /// … and a voice not marked as background is reported (speech there would be summarized).
        public var leaked: TimeInterval = 0
        /// Only the conversation's speakers talk.
        public var conversationOnly: TimeInterval = 0
        /// … and only voices marked as background are reported.
        public var lost: TimeInterval = 0
    }

    public static func backgroundTime(reference: [SpeakerTurn], hypothesis: [SpeakerTurn], background: Set<Int>,
                                      marked: Set<Int>) -> BackgroundTime
    {
        // Reference speakers are tagged 2n, hypothesis voices 2n + 1.
        let tagged = reference.map { SpeakerTurn(speaker: $0.speaker * 2, start: $0.start, end: $0.end) }
            + hypothesis.map { SpeakerTurn(speaker: $0.speaker * 2 + 1, start: $0.start, end: $0.end) }
        var time = BackgroundTime()
        for piece in SpeakerTurns.activity(tagged) {
            let length = piece.end - piece.start
            let speakers = piece.speakers.filter { $0 % 2 == 0 }.map { $0 / 2 }
            let voices = piece.speakers.filter { $0 % 2 == 1 }.map { $0 / 2 }
            guard !speakers.isEmpty else { continue }
            if speakers.allSatisfy(background.contains) {
                time.backgroundOnly += length
                if voices.contains(where: { !marked.contains($0) }) { time.leaked += length }
            } else if !speakers.contains(where: background.contains) {
                time.conversationOnly += length
                if !voices.isEmpty, voices.allSatisfy(marked.contains) { time.lost += length }
            }
        }
        return time
    }
}
