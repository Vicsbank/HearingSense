import SpeakerDiarization
import Testing

@Suite struct VoicePrintTests {
    @Test func similarityIsTheCosine() {
        #expect(abs(VoicePrint.similarity([1, 0], [2, 0]) - 1) < 1e-9)
        #expect(abs(VoicePrint.similarity([1, 0], [0, 3])) < 1e-9)
        #expect(VoicePrint.similarity([1, 0], [1]) == 0)
        #expect(VoicePrint.similarity([], []) == 0)
    }

    @Test func meanWeighsUnitVectors() {
        let mean = VoicePrint.mean([[2, 0], [0, 4], []], weights: [3, 1, 5])
        #expect(mean == [3, 1])
        #expect(VoicePrint.mean([[]], weights: [1]).isEmpty)
    }

    @Test func soloSpansLeaveOutOverlapAndShortPieces() {
        let turns = [SpeakerTurn(speaker: 1, start: 0, end: 3), SpeakerTurn(speaker: 2, start: 2, end: 5), SpeakerTurn(speaker: 1, start: 6, end: 6.5)]
        let spans = VoicePrint.soloSpans(of: turns)
        #expect(spans[1]?.count == 1)
        #expect(spans[1]?.first?.end == 2)
        #expect(spans[2]?.first?.start == 3)
    }

    @Test func theListenerIsTheClearlyClosestVoice() {
        #expect(VoicePrint.listener(similarities: [1: 0.95, 2: 0.3, 3: 0.6], threshold: 0.75) == 1)
        #expect(VoicePrint.listener(similarities: [1: 0.7, 2: 0.3], threshold: 0.75) == nil)
        #expect(VoicePrint.listener(similarities: [1: 0.82, 2: 0.8], threshold: 0.75) == nil)
        #expect(VoicePrint.listener(similarities: [:], threshold: 0.75) == nil)
    }
}
