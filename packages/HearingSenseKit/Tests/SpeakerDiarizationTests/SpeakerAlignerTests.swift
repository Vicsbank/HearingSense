import Foundation
import Testing
@testable import SpeakerDiarization

@Suite struct SpeakerAlignerTests {
    private func turn(_ speaker: Int, _ start: TimeInterval, _ end: TimeInterval) -> SpeakerTurn {
        SpeakerTurn(speaker: speaker, start: start, end: end)
    }

    @Test func eachUtteranceGoesToTheSpeakerTalkingThroughIt() {
        let turns = [turn(1, 0, 4), turn(2, 4.5, 9), turn(1, 9.5, 12)]
        let result = SpeakerAligner.assign(utterances: [(0.2, 3.8), (4.6, 8.9), (9.6, 11.8)], turns: turns)
        #expect(result.map(\.speaker) == [1, 2, 1])
        #expect(result.allSatisfy { $0.outcome == .assigned && $0.overlapSeconds == 0 })
    }

    @Test func aShortInterjectionDoesNotTakeTheUtterance() {
        // Speaker 2 says a word while speaker 1 keeps talking.
        let turns = [turn(1, 0, 10), turn(2, 4, 4.8)]
        let result = SpeakerAligner.assign(utterances: [(0, 10)], turns: turns)
        #expect(result[0].speaker == 1)
        #expect(abs(result[0].overlapSeconds - 0.8) < 1e-9)
        #expect(result[0].dominance > 0.9)
    }

    @Test func twoPeopleTalkingOverEachOtherNameNobody() {
        let turns = [turn(1, 0, 6), turn(2, 1, 6)]
        let result = SpeakerAligner.assign(utterances: [(0, 6)], turns: turns)
        #expect(result[0].speaker == nil)
        #expect(result[0].outcome == .mixedSpeakers)
        #expect(result[0].overlapSeconds > 4.9)
    }

    @Test func aChangeOfSpeakerInsideAnUtteranceNamesNobody() {
        let turns = [turn(1, 0, 3), turn(2, 3, 6)]
        let result = SpeakerAligner.assign(utterances: [(0, 6)], turns: turns)
        #expect(result[0].speaker == nil)
        #expect(result[0].outcome == .mixedSpeakers)
    }

    @Test func anUtteranceNobodyWasHeardInHasNoSpeaker() {
        let turns = [turn(1, 0, 3)]
        let result = SpeakerAligner.assign(utterances: [(10, 14), (2.5, 9)], turns: turns)
        #expect(result[0].speaker == nil)
        #expect(result[0].outcome == .noSpeakerHeard)
        // Half a second of a 6.5 s utterance is not enough to name its speaker.
        #expect(result[1].speaker == nil)
        #expect(result[1].outcome == .noSpeakerHeard)
        #expect(SpeakerAligner.assign(utterances: [(0, 2)], turns: []).first?.outcome == .noSpeakerHeard)
    }

    @Test func theRecognizersTimesMayBeSlightlyOff() {
        // The utterance starts 0.1 s before the diarizer's turn and ends 0.1 s after it.
        let result = SpeakerAligner.assign(utterances: [(4.9, 8.1)], turns: [turn(2, 5, 8), turn(1, 0, 4.85)])
        #expect(result[0].speaker == 2)
    }

    @Test func splitTurnsOfOneSpeakerCountOnce() {
        // The same speaker reported twice for the same seconds must not look like an overlap.
        let turns = [turn(1, 0, 5), turn(1, 2, 5), turn(2, 5.2, 6)]
        let result = SpeakerAligner.assign(utterances: [(0, 5)], turns: turns)
        #expect(result[0].speaker == 1)
        #expect(result[0].overlapSeconds == 0)
    }

    @Test func aTieNamesNobody() {
        let result = SpeakerAligner.assign(utterances: [(0, 4)], turns: [turn(1, 0, 2), turn(2, 2, 4)],
                                           policy: { var policy = SpeakerAlignmentPolicy(); policy.minimumDominance = 0.5; policy.padding = 0; return policy }())
        #expect(result[0].speaker == nil)
    }

    @Test func speakersAreNumberedByFirstAppearance() {
        let turns = SpeakerTurns.numbered([(label: "S7", start: 5, end: 8), (label: "S2", start: 0, end: 4),
                                           (label: "S7", start: 9, end: 9.02), (label: "S9", start: 8.5, end: 12),
                                           (label: "S2", start: 12, end: 14)], minimumDuration: 0.05)
        #expect(turns.map(\.speaker) == [1, 2, 3, 1])
        #expect(turns.map(\.start) == [0, 5, 8.5, 12])
        #expect(SpeakerTurns.speakers(in: turns) == [1, 2, 3])
        #expect(abs(SpeakerTurns.overlapSeconds([turn(1, 0, 5), turn(2, 4, 6), turn(3, 4.5, 4.75)]) - 1) < 1e-9)
    }
}

@Suite struct SpeakerContinuityTests {
    private func turn(_ speaker: Int, _ start: TimeInterval, _ end: TimeInterval) -> SpeakerTurn {
        SpeakerTurn(speaker: speaker, start: start, end: end)
    }

    @Test func aLaterAnalysisKeepsTheEarlierNumbers() {
        let earlier = [turn(1, 100, 110), turn(2, 110, 125), turn(1, 125, 130)]
        // The new run numbered the same voices the other way round and hears a third one later.
        let new = [turn(1, 110.2, 124.8), turn(2, 125.1, 130), turn(2, 131, 140), turn(3, 141, 150)]
        let result = SpeakerContinuity.renumbered(new, matching: earlier)
        #expect(result.map(\.speaker) == [2, 1, 1, 3])
        #expect(result.map(\.start) == new.map(\.start))
    }

    @Test func withoutSharedAudioTheNumbersGoOnAfterTheEarlierOnes() {
        let earlier = [turn(1, 0, 10), turn(2, 10, 20)]
        let result = SpeakerContinuity.renumbered([turn(1, 30, 40), turn(2, 40, 50)], matching: earlier)
        // Nothing shows who is who, so nobody is called by an earlier number.
        #expect(result.map(\.speaker) == [3, 4])
        #expect(SpeakerContinuity.renumbered([turn(1, 0, 5)], matching: []).map(\.speaker) == [1])
    }

    @Test func aVoiceSharedAlmostEquallyWithTwoEarlierSpeakersGetsANewNumber() {
        let earlier = [turn(1, 0, 10), turn(2, 10, 20)]
        let result = SpeakerContinuity.renumbered([turn(1, 5, 14)], matching: earlier)
        #expect(result.map(\.speaker) == [3])
    }

    @Test func twoNewSpeakersNeverShareOneEarlierNumber() {
        let earlier = [turn(1, 0, 20)]
        let result = SpeakerContinuity.renumbered([turn(1, 0, 12), turn(2, 12, 20)], matching: earlier)
        #expect(result.map(\.speaker) == [1, 2])
    }
}

@Suite("Speaker alignment word by word")
struct SpeakerWordAlignmentTests {
    private func words(from start: TimeInterval, count: Int, length: TimeInterval = 0.4) -> [(start: TimeInterval, end: TimeInterval)] {
        (0 ..< count).map { (start: start + Double($0) * length, end: start + Double($0 + 1) * length) }
    }

    @Test("A sentence somebody talks over for a moment keeps its speaker")
    func briefOverlapKeepsSpeaker() {
        // Speaker 1 talks for 4 s; speaker 2 talks over the first 2 s of it.
        let turns = [SpeakerTurn(speaker: 1, start: 0, end: 4), SpeakerTurn(speaker: 2, start: 0, end: 2)]
        let whole = SpeakerAligner.assign(utterances: [(start: 0, end: 4)], turns: turns)
        #expect(whole[0].outcome == .mixedSpeakers)
        let voted = SpeakerAligner.assign(utterances: [(start: 0, end: 4)], words: [words(from: 0, count: 10)], turns: turns)
        #expect(voted[0].speaker == 1)
        #expect(voted[0].outcome == .assigned)
        #expect(voted[0].overlapSeconds > 1.9)
    }

    @Test("A sentence said entirely while another person talks gets no speaker")
    func wholeOverlapStaysUnassigned() {
        let turns = [SpeakerTurn(speaker: 1, start: 0, end: 4), SpeakerTurn(speaker: 2, start: 0, end: 4)]
        let voted = SpeakerAligner.assign(utterances: [(start: 0, end: 4)], words: [words(from: 0, count: 10)], turns: turns)
        #expect(voted[0].speaker == nil)
        #expect(voted[0].outcome == .mixedSpeakers)
    }

    @Test("A sentence split between two voices gets no speaker")
    func changeOfVoiceStaysUnassigned() {
        let turns = [SpeakerTurn(speaker: 1, start: 0, end: 2), SpeakerTurn(speaker: 2, start: 2, end: 4)]
        let voted = SpeakerAligner.assign(utterances: [(start: 0, end: 4)], words: [words(from: 0, count: 10)], turns: turns)
        #expect(voted[0].speaker == nil)
        #expect(voted[0].outcome == .mixedSpeakers)
    }

    @Test("Too few clear words: no speaker")
    func fewClearWordsStayUnassigned() {
        // Only the last 3 of 10 words are clear of the other voice.
        let turns = [SpeakerTurn(speaker: 1, start: 0, end: 4), SpeakerTurn(speaker: 2, start: 0, end: 2.8)]
        let voted = SpeakerAligner.assign(utterances: [(start: 0, end: 4)], words: [words(from: 0, count: 10)], turns: turns)
        #expect(voted[0].speaker == nil)
    }

    @Test("Nobody heard, and utterances without word times")
    func silenceAndFallback() {
        let turns = [SpeakerTurn(speaker: 1, start: 0, end: 4)]
        let voted = SpeakerAligner.assign(utterances: [(start: 10, end: 12), (start: 0, end: 4)], words: [words(from: 10, count: 4)],
                                          turns: turns)
        #expect(voted[0].outcome == .noSpeakerHeard)
        // The second utterance has no word times: judged as a whole.
        #expect(voted[1].speaker == 1)
    }

    @Test("Word times spread over a script line cover it in order")
    func spreadWords() {
        let line = AlignmentEvaluation.ScriptLine(speaker: 1, start: 2, end: 5, text: "one three seven")
        let spans = AlignmentEvaluation.spreadWords(of: line)
        #expect(spans.count == 3)
        #expect(spans.first?.start == 2)
        #expect(abs((spans.last?.end ?? 0) - 5) < 1e-9)
        #expect(zip(spans, spans.dropFirst()).allSatisfy { abs($0.end - $1.start) < 1e-9 })
        #expect(AlignmentEvaluation.spreadWords(of: .init(speaker: 1, start: 2, end: 5, text: " ")).isEmpty)
    }
}
