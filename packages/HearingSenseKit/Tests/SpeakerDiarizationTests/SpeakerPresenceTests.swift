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
}
