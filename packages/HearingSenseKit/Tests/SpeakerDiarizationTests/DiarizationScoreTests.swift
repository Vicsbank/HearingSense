import Foundation
import Testing
@testable import SpeakerDiarization

@Suite struct DiarizationScoreTests {
    private func turn(_ speaker: Int, _ start: TimeInterval, _ end: TimeInterval) -> SpeakerTurn {
        SpeakerTurn(speaker: speaker, start: start, end: end)
    }

    @Test func aPerfectHypothesisWithOtherNumbersHasNoError() {
        let reference = [turn(1, 0, 10), turn(2, 10, 20), turn(1, 20, 25)]
        let hypothesis = [turn(2, 0, 10), turn(1, 10, 20), turn(2, 20, 25)]
        let score = DiarizationScore.score(hypothesis: hypothesis, reference: reference)
        #expect(score.errorRate == 0)
        #expect(score.referenceSpeech == 25)
        #expect(score.mapping == [2: 1, 1: 2])
    }

    @Test func missedFalseAlarmAndConfusionAreCountedInSpeakerSeconds() {
        let reference = [turn(1, 0, 10), turn(2, 10, 20)]
        // 2 s of speaker 1 not found, 3 s of speaker 2 given to speaker 1, 4 s of talk where nobody spoke.
        let hypothesis = [turn(1, 2, 13), turn(2, 13, 24)]
        let score = DiarizationScore.score(hypothesis: hypothesis, reference: reference)
        #expect(abs(score.missed - 2) < 1e-9)
        #expect(abs(score.confusion - 3) < 1e-9)
        #expect(abs(score.falseAlarm - 4) < 1e-9)
        #expect(abs(score.errorRate - 9.0 / 20) < 1e-9)
    }

    @Test func theSecondSpeakerOfOverlappingTalkCounts() {
        let reference = [turn(1, 0, 10), turn(2, 6, 12)]
        // Overlap 6 … 10 s: a hypothesis that keeps one speaker at a time misses 4 speaker-seconds.
        let exclusive = [turn(1, 0, 8), turn(2, 8, 12)]
        let one = DiarizationScore.score(hypothesis: exclusive, reference: reference)
        #expect(abs(one.referenceSpeech - 16) < 1e-9)
        #expect(abs(one.missed - 4) < 1e-9)
        #expect(one.confusion == 0)
        let both = DiarizationScore.score(hypothesis: reference, reference: reference)
        #expect(both.errorRate == 0)
    }

    @Test func oneHypothesisSpeakerForTwoPeopleIsConfusion() {
        let reference = [turn(1, 0, 10), turn(2, 10, 18)]
        let score = DiarizationScore.score(hypothesis: [turn(1, 0, 18)], reference: reference)
        #expect(abs(score.confusion - 8) < 1e-9)
        #expect(score.mapping == [1: 1])
        // An extra hypothesis speaker for one person is confusion too, not a new person found.
        let split = DiarizationScore.score(hypothesis: [turn(1, 0, 5), turn(2, 5, 10)], reference: [turn(1, 0, 10)])
        #expect(abs(split.confusion - 5) < 1e-9)
    }

    @Test func emptyInputs() {
        #expect(DiarizationScore.score(hypothesis: [], reference: []).errorRate == 0)
        #expect(DiarizationScore.score(hypothesis: [], reference: [turn(1, 0, 4)]).errorRate == 1)
        #expect(DiarizationScore.score(hypothesis: [turn(1, 0, 4)], reference: []).falseAlarm == 4)
    }
}
