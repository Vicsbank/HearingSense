import Foundation
import Testing
@testable import SpeakerDiarization

@Suite("The listener's enrolled voice")
struct EnrolledVoiceTests {
    private let gap = EnrolledVoice.gapSeconds

    @Test("The voice of the enrollment part is the listener in the audio")
    func found() {
        // 10 s of enrollment (voice 7), then the audio: voice 3 first, voice 7 second.
        let joined = [SpeakerTurn(speaker: 7, start: 0.2, end: 9.8),
                      SpeakerTurn(speaker: 3, start: 10 + gap + 1, end: 10 + gap + 5),
                      SpeakerTurn(speaker: 7, start: 10 + gap + 5, end: 10 + gap + 9)]
        let result = EnrolledVoice.split(joined, enrollmentSeconds: 10)
        #expect(result.turns.map(\.speaker) == [1, 2])
        #expect(abs(result.turns[0].start - 1) < 1e-9 && abs(result.turns[1].end - 9) < 1e-9)
        #expect(result.listener == 2)
    }

    @Test("An enrolled voice that does not talk in the audio gives no listener")
    func absent() {
        let joined = [SpeakerTurn(speaker: 1, start: 0, end: 10), SpeakerTurn(speaker: 2, start: 12, end: 20)]
        let result = EnrolledVoice.split(joined, enrollmentSeconds: 10)
        #expect(result.listener == nil)
        #expect(result.turns.map(\.speaker) == [1])
    }

    @Test("Two voices heard in the enrollment part, or too little of one, give no listener")
    func unclear() {
        let two = [SpeakerTurn(speaker: 1, start: 0, end: 5), SpeakerTurn(speaker: 2, start: 5, end: 10),
                   SpeakerTurn(speaker: 1, start: 12, end: 20)]
        #expect(EnrolledVoice.split(two, enrollmentSeconds: 10).listener == nil)
        let short = [SpeakerTurn(speaker: 1, start: 0, end: 2), SpeakerTurn(speaker: 1, start: 12, end: 20)]
        #expect(EnrolledVoice.split(short, enrollmentSeconds: 10).listener == nil)
    }

    @Test("A turn that runs from the enrollment into the audio is cut at the audio's start")
    func straddling() {
        let joined = [SpeakerTurn(speaker: 1, start: 0, end: 10 + gap + 2)]
        let result = EnrolledVoice.split(joined, enrollmentSeconds: 10)
        #expect(result.turns == [SpeakerTurn(speaker: 1, start: 0, end: 2)])
        #expect(result.listener == 1)
    }

    @Test("Without an enrollment the diarizer's turns pass through")
    func plain() async throws {
        let diarizer = ScriptedDiarizer([SpeakerTurn(speaker: 1, start: 0, end: 4)])
        let result = try await EnrolledVoice.diarize([Float](repeating: 0, count: 16000), enrollment: [], diarizer: diarizer)
        #expect(result.turns.count == 1 && result.listener == nil)
    }
}
