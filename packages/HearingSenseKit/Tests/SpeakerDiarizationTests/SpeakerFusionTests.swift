import Foundation
import Testing
@testable import SpeakerDiarization

@Suite("Two diarizers joined")
struct SpeakerFusionTests {
    @Test("Speech the primary diarizer missed is added under the speaker the secondary voice is tied to")
    func fillsGaps() {
        // The primary one hears speaker 1 at 0–4 and 10–14 and speaker 2 at 5–9; it misses 15–18.
        let primary = [SpeakerTurn(speaker: 1, start: 0, end: 4), SpeakerTurn(speaker: 2, start: 5, end: 9),
                       SpeakerTurn(speaker: 1, start: 10, end: 14)]
        let secondary = [SpeakerTurn(speaker: 7, start: 0, end: 4), SpeakerTurn(speaker: 8, start: 5, end: 9),
                         SpeakerTurn(speaker: 7, start: 10, end: 14), SpeakerTurn(speaker: 8, start: 15, end: 18)]
        let result = SpeakerFusion.fuse(primary: primary, secondary: secondary)
        #expect(result.turns.contains(SpeakerTurn(speaker: 2, start: 15, end: 18)))
        #expect(result.turns.count == 4)
        #expect(abs(result.addedSeconds - 3) < 1e-9)
        #expect(result.tied == 2 && result.ambiguous == 0 && result.added == 0)
    }

    @Test("A secondary voice that is two primary speakers at once fills nothing")
    func mergedVoice() {
        let primary = [SpeakerTurn(speaker: 1, start: 0, end: 4), SpeakerTurn(speaker: 2, start: 5, end: 9)]
        let secondary = [SpeakerTurn(speaker: 7, start: 0, end: 4), SpeakerTurn(speaker: 7, start: 5, end: 9),
                         SpeakerTurn(speaker: 7, start: 12, end: 16)]
        let result = SpeakerFusion.fuse(primary: primary, secondary: secondary)
        #expect(result.turns == primary)
        #expect(result.ambiguous == 1)
    }

    @Test("What the primary diarizer reports is never changed")
    func primaryStands() {
        let primary = [SpeakerTurn(speaker: 1, start: 0, end: 6)]
        // The secondary one calls the second half another voice.
        let secondary = [SpeakerTurn(speaker: 7, start: 0, end: 3), SpeakerTurn(speaker: 8, start: 3, end: 6)]
        #expect(SpeakerFusion.fuse(primary: primary, secondary: secondary).turns == primary)
    }

    @Test("A voice the primary diarizer never heard becomes a speaker of its own, if it talks long enough")
    func newSpeaker() {
        let primary = [SpeakerTurn(speaker: 1, start: 0, end: 4)]
        let secondary = [SpeakerTurn(speaker: 7, start: 0, end: 4), SpeakerTurn(speaker: 8, start: 6, end: 11),
                         SpeakerTurn(speaker: 9, start: 12, end: 13)]
        let result = SpeakerFusion.fuse(primary: primary, secondary: secondary)
        #expect(result.turns.contains(SpeakerTurn(speaker: 2, start: 6, end: 11)))
        #expect(!result.turns.contains { $0.start == 12 })
        #expect(result.added == 1)
        var never = SpeakerFusion.Policy()
        never.newSpeakerSeconds = nil
        #expect(SpeakerFusion.fuse(primary: primary, secondary: secondary, policy: never).turns == primary)
    }

    @Test("Only the part of a secondary turn outside the primary speech is added")
    func partialOverlap() {
        let primary = [SpeakerTurn(speaker: 1, start: 0, end: 4)]
        let secondary = [SpeakerTurn(speaker: 7, start: 0, end: 6)]
        let result = SpeakerFusion.fuse(primary: primary, secondary: secondary)
        #expect(result.turns == [SpeakerTurn(speaker: 1, start: 0, end: 4), SpeakerTurn(speaker: 1, start: 4, end: 6)])
    }
}
