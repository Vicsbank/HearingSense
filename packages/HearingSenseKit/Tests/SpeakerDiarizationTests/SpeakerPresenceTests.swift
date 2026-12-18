import Foundation
import Testing
@testable import SpeakerDiarization

@Suite("Speaker presence (level relative to the loudest voice)")
struct SpeakerPresenceTests {
    /// A tone of `amplitude` from `start` to `end` seconds at 16 kHz.
    private func audio(_ parts: [(start: Double, end: Double, amplitude: Float)], seconds: Double) -> [Float] {
        var samples = [Float](repeating: 0, count: Int(seconds * 16000))
        for part in parts {
            for index in Int(part.start * 16000) ..< Int(part.end * 16000) {
                samples[index] += part.amplitude * Float(sin(Double(index) * 0.2))
            }
        }
        return samples
    }

    @Test("A voice far quieter than the loudest is background; the loudest never is")
    func quietVoiceIsBackground() {
        let samples = audio([(0, 4, 0.5), (4, 8, 0.4), (8, 12, 0.02)], seconds: 12)
        let turns = [SpeakerTurn(speaker: 1, start: 0, end: 4), SpeakerTurn(speaker: 2, start: 4, end: 8), SpeakerTurn(speaker: 3, start: 8, end: 12)]
        let levels = SpeakerPresence.levels(samples: samples, sampleRate: 16000, turns: turns)
        #expect(levels.map(\.speaker) == [1, 2, 3])
        #expect(levels[0].relativeDecibels == 0)
        #expect(abs(levels[1].relativeDecibels + 1.94) < 0.2)
        #expect(abs(levels[2].relativeDecibels + 27.96) < 0.2)
        #expect(SpeakerPresence.background(levels) == [3])
    }

    @Test("Overlapping talk is not measured, and a voice with too little solo speech is not judged")
    func overlapAndShortVoices() {
        let samples = audio([(0, 6, 0.5), (5, 6, 0.01)], seconds: 6)
        let turns = [SpeakerTurn(speaker: 1, start: 0, end: 6), SpeakerTurn(speaker: 2, start: 5, end: 6)]
        let levels = SpeakerPresence.levels(samples: samples, sampleRate: 16000, turns: turns)
        #expect(levels.map(\.speaker) == [1])
        let brief = [SpeakerTurn(speaker: 1, start: 0, end: 4), SpeakerTurn(speaker: 2, start: 4, end: 5)]
        let quiet = audio([(0, 4, 0.5), (4, 5, 0.01)], seconds: 5)
        #expect(SpeakerPresence.background(SpeakerPresence.levels(samples: quiet, sampleRate: 16000, turns: brief)).isEmpty)
        #expect(SpeakerPresence.levels(samples: [], sampleRate: 16000, turns: turns).isEmpty)
    }

    @Test("A short loud sound is not the reference: the people talking stay foreground, a distant voice is still background")
    func shortLoudSoundIsNotTheReference() {
        // 2.2 s of something loud, two people talking at length, one voice far away.
        let samples = audio([(0, 2.2, 0.9), (3, 43, 0.1), (43, 83, 0.09), (83, 113, 0.03)], seconds: 113)
        let turns = [
            SpeakerTurn(speaker: 1, start: 0, end: 2.2), SpeakerTurn(speaker: 2, start: 3, end: 43),
            SpeakerTurn(speaker: 3, start: 43, end: 83), SpeakerTurn(speaker: 4, start: 83, end: 113),
        ]
        let levels = SpeakerPresence.levels(samples: samples, sampleRate: 16000, turns: turns)
        #expect(levels[1].relativeDecibels == 0)
        #expect(levels[0].relativeDecibels > 15)
        #expect(SpeakerPresence.background(levels) == [4])
    }

    @Test("A loud voice with enough speech is the reference even when others talk more")
    func loudVoiceWithEnoughSpeechIsTheReference() {
        let samples = audio([(0, 12, 0.5), (12, 60, 0.1)], seconds: 60)
        let turns = [SpeakerTurn(speaker: 1, start: 0, end: 12), SpeakerTurn(speaker: 2, start: 12, end: 60)]
        let levels = SpeakerPresence.levels(samples: samples, sampleRate: 16000, turns: turns)
        #expect(levels[0].relativeDecibels == 0)
        #expect(SpeakerPresence.background(levels) == [2])
    }
}
