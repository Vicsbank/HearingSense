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
}
