import Foundation
import Testing
@testable import SpeakerDiarization

@Suite("Cutting an utterance where the speaker changes")
struct SpeakerPieceTests {
    private func words(_ count: Int, from start: TimeInterval = 0, each: TimeInterval = 0.4) -> [(start: TimeInterval, end: TimeInterval)] {
        (0 ..< count).map { (start: start + Double($0) * each, end: start + Double($0 + 1) * each) }
    }

    @Test("An answer and the next question in one utterance become two pieces")
    func twoSpeakers() {
        // Ten words: speaker 1 for 2.4 s (six words), then speaker 2.
        let turns = [SpeakerTurn(speaker: 1, start: 0, end: 2.4), SpeakerTurn(speaker: 2, start: 2.4, end: 4)]
        let pieces = SpeakerAligner.pieces(words: words(10), turns: turns)
        #expect(pieces == [SpeakerAligner.Piece(words: 0 ..< 6, speaker: 1), SpeakerAligner.Piece(words: 6 ..< 10, speaker: 2)])
    }

    @Test("One speaker, a short interjection, or a short utterance is not cut")
    func notCut() {
        #expect(SpeakerAligner.pieces(words: words(10), turns: [SpeakerTurn(speaker: 1, start: 0, end: 4)]).isEmpty)
        // Two words of another voice in the middle.
        let interjection = [SpeakerTurn(speaker: 1, start: 0, end: 1.6), SpeakerTurn(speaker: 2, start: 1.6, end: 2.4),
                            SpeakerTurn(speaker: 1, start: 2.4, end: 4)]
        #expect(SpeakerAligner.pieces(words: words(10), turns: interjection).isEmpty)
        let short = [SpeakerTurn(speaker: 1, start: 0, end: 0.8), SpeakerTurn(speaker: 2, start: 0.8, end: 1.6)]
        #expect(SpeakerAligner.pieces(words: words(4), turns: short).isEmpty)
    }

    @Test("Words nobody was heard in join the run before them")
    func silentWords() {
        // Speaker 1 for four words, a silent word, speaker 2 for five.
        let turns = [SpeakerTurn(speaker: 1, start: 0, end: 1.6), SpeakerTurn(speaker: 2, start: 2.0, end: 4)]
        let pieces = SpeakerAligner.pieces(words: words(10), turns: turns)
        #expect(pieces.map(\.words) == [0 ..< 5, 5 ..< 10])
        #expect(pieces.map(\.speaker) == [1, 2])
    }

    @Test("A piece said mostly while two people talk stops the cut")
    func unclearPiece() {
        // The second half is all overlap: nobody clearly leads there.
        let turns = [SpeakerTurn(speaker: 1, start: 0, end: 4), SpeakerTurn(speaker: 2, start: 2, end: 4)]
        #expect(SpeakerAligner.pieces(words: words(10), turns: turns).isEmpty)
    }

    @Test("Joined script lines keep each word's speaker")
    func joinedLines() {
        let script = [AlignmentEvaluation.ScriptLine(speaker: 1, start: 0, end: 2, text: "we meet at the north gate"),
                      AlignmentEvaluation.ScriptLine(speaker: 2, start: 2.2, end: 4, text: "is that before nine"),
                      AlignmentEvaluation.ScriptLine(speaker: 1, start: 6, end: 8, text: "yes a quarter to nine")]
        let lines = AlignmentEvaluation.joined(script, maximumGap: 0.6)
        #expect(lines.count == 2)
        #expect(lines[0].speakers == [1, 1, 1, 1, 1, 1, 2, 2, 2, 2])
        let turns = [SpeakerTurn(speaker: 5, start: 0, end: 2.1), SpeakerTurn(speaker: 6, start: 2.1, end: 4), SpeakerTurn(speaker: 5, start: 6, end: 8)]
        let whole = AlignmentEvaluation.wordTally(lines, turns: turns, mapping: [5: 1, 6: 2], cut: false)
        let cut = AlignmentEvaluation.wordTally(lines, turns: turns, mapping: [5: 1, 6: 2], cut: true)
        #expect(whole.right == 5 && whole.none == 10)
        #expect(cut.right == 15 && cut.wrong == 0)
    }
}
