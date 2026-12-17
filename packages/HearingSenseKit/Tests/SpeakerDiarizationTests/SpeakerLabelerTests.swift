import AVFAudio
import Foundation
import Testing
@testable import SpeakerDiarization

/// A diarizer with scripted turns; records what it was given. Synthetic.
final class ScriptedDiarizer: SpeakerDiarizing, @unchecked Sendable {
    private let lock = NSLock()
    private var script: [SpeakerTurn]
    private(set) var receivedSampleCounts: [Int] = []
    var failure: (any Error)?

    init(_ script: [SpeakerTurn]) { self.script = script }

    func prepare() async throws {}
    func release() async {}

    func diarize(_ samples: [Float]) async throws -> [SpeakerTurn] {
        try lock.withLock {
            receivedSampleCounts.append(samples.count)
            if let failure { throw failure }
            return script
        }
    }
}

@Suite struct SpeakerLabelerTests {
    private let origin = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func clip(seconds: TimeInterval, rate: Double = 48000, startOffset: TimeInterval = 0) -> ConversationAudioBuffer.Clip {
        let count = Int(seconds * rate)
        let samples = (0 ..< count).map { Int16(8000 * sin(2 * Double.pi * 220 * Double($0) / rate)) }
        return ConversationAudioBuffer.Clip(samples: samples, sampleRate: rate, start: origin.addingTimeInterval(startOffset))
    }

    @Test func utterancesGetTheSpeakerOfTheirAudio() async throws {
        let diarizer = ScriptedDiarizer([SpeakerTurn(speaker: 1, start: 0, end: 4), SpeakerTurn(speaker: 2, start: 4.2, end: 8),
                                         SpeakerTurn(speaker: 1, start: 7, end: 10)])
        let utterances = [(origin.addingTimeInterval(0.1), origin.addingTimeInterval(3.9)),
                          (origin.addingTimeInterval(4.3), origin.addingTimeInterval(6.8)),
                          (origin.addingTimeInterval(7.1), origin.addingTimeInterval(8)),
                          (origin.addingTimeInterval(8.2), origin.addingTimeInterval(9.9))]
        let labels = try await SpeakerLabeler.label(utterances: utterances.map { (start: $0.0, end: $0.1) }, clip: clip(seconds: 10),
                                                    diarizer: diarizer)
        #expect(labels.speakers == [1, 2, nil, 1])
        #expect(labels.assignments[2].outcome == .mixedSpeakers)
        #expect(labels.speakerCount == 2)
        #expect(labels.assignedCount == 3)
        #expect(abs(labels.audioSeconds - 10) < 0.001)
        // The diarizer was given 16 kHz audio of the same length.
        #expect(abs(diarizer.receivedSampleCounts[0] - 160_000) <= 1100)
        // Turns are kept on the wall clock.
        #expect(abs(labels.turns[1].start - (origin.timeIntervalSinceReferenceDate + 4.2)) < 1e-6)
        // The log line holds counts only.
        #expect(labels.diagnosticSummary.contains("2 speaker(s)"))
        #expect(labels.diagnosticSummary.contains("3 of 4 utterance(s) assigned"))
    }

    @Test func aClipThatStartsLaterShiftsTheTurns() async throws {
        // The audio starts 20 s after the origin; the diarizer's times are relative to the clip.
        let diarizer = ScriptedDiarizer([SpeakerTurn(speaker: 1, start: 1, end: 5)])
        let labels = try await SpeakerLabeler.label(
            utterances: [(start: origin.addingTimeInterval(21.2), end: origin.addingTimeInterval(24.8)),
                         (start: origin.addingTimeInterval(1.2), end: origin.addingTimeInterval(4.8))],
            clip: clip(seconds: 6, rate: 16000, startOffset: 20), diarizer: diarizer)
        #expect(labels.speakers == [1, nil])
        #expect(diarizer.receivedSampleCounts == [96000])
    }

    @Test func speakerNumbersContinueFromAnEarlierAnalysis() async throws {
        let base = origin.timeIntervalSinceReferenceDate
        let earlier = [SpeakerTurn(speaker: 1, start: base, end: base + 5), SpeakerTurn(speaker: 2, start: base + 5, end: base + 10)]
        // The second run starts 4 s later and numbers the speakers in its own order.
        let diarizer = ScriptedDiarizer([SpeakerTurn(speaker: 1, start: 1, end: 6), SpeakerTurn(speaker: 2, start: 6, end: 10)])
        let labels = try await SpeakerLabeler.label(
            utterances: [(start: origin.addingTimeInterval(10.5), end: origin.addingTimeInterval(13.5))],
            clip: clip(seconds: 10, rate: 16000, startOffset: 4), diarizer: diarizer, earlier: earlier)
        // Run 2's "speaker 1" talked from 5 … 10 s, which was speaker 2 before; its "speaker 2" is new.
        #expect(labels.turns.map(\.speaker) == [2, 3])
        #expect(labels.speakers == [3])
    }

    @Test func tooLittleAudioIsNotAnalysed() async {
        let diarizer = ScriptedDiarizer([])
        await #expect(throws: SpeakerLabeler.Failure.audioTooShort) {
            try await SpeakerLabeler.label(utterances: [], clip: clip(seconds: 1), diarizer: diarizer)
        }
        #expect(diarizer.receivedSampleCounts.isEmpty)
    }

    @Test func aFailingDiarizerFailsTheLabelling() async {
        struct Broken: Error {}
        let diarizer = ScriptedDiarizer([])
        diarizer.failure = Broken()
        await #expect(throws: Broken.self) {
            try await SpeakerLabeler.label(utterances: [], clip: clip(seconds: 5), diarizer: diarizer)
        }
    }

    @Test func resamplingKeepsLengthAndLevel() throws {
        let rate = 48000.0
        let source = (0 ..< 96000).map { Int16(16000 * sin(2 * Double.pi * 440 * Double($0) / rate)) }
        let result = try AudioResampler.resampled(source, from: rate, to: 16000)
        #expect(abs(result.count - 32000) <= 600)
        let middle = result[8000 ..< 24000]
        let peak = middle.map(abs).max() ?? 0
        #expect(abs(peak - 16000.0 / 32768) < 0.03)
        // The tone is still 440 Hz: about 880 zero crossings in one second.
        let second = Array(result[8000 ..< 24000])
        let crossings = zip(second, second.dropFirst()).count(where: { ($0 < 0) != ($1 < 0) })
        #expect(abs(crossings - 880) <= 4)
        #expect(try AudioResampler.resampled([16384, -16384], from: 16000, to: 16000) == [0.5, -0.5])
        #expect(try AudioResampler.resampled([], from: 48000, to: 16000).isEmpty)
    }
}

@Suite("Background voices in the labels")
struct SpeakerLabelerBackgroundTests {
    private let origin = Date(timeIntervalSinceReferenceDate: 800_000_000)

    /// 0–4 s loud, 4–8 s loud, 8–12 s twenty times quieter, at 16 kHz.
    private var clip: ConversationAudioBuffer.Clip {
        let samples = (0 ..< 12 * 16000).map { index -> Int16 in
            let amplitude = index < 8 * 16000 ? 12000.0 : 600.0
            return Int16(amplitude * sin(Double(index) * 0.2))
        }
        return ConversationAudioBuffer.Clip(samples: samples, sampleRate: 16000, start: origin)
    }

    private var utterances: [(start: Date, end: Date)] {
        [(0.2, 3.8), (4.2, 7.8), (8.2, 11.8)].map { (start: origin.addingTimeInterval($0.0), end: origin.addingTimeInterval($0.1)) }
    }

    @Test("A much quieter voice is background, and its utterances are flagged")
    func quietVoiceIsFlagged() async throws {
        let diarizer = ScriptedDiarizer([SpeakerTurn(speaker: 1, start: 0, end: 4), SpeakerTurn(speaker: 2, start: 4, end: 8),
                                         SpeakerTurn(speaker: 3, start: 8, end: 12)])
        let labels = try await SpeakerLabeler.label(utterances: utterances, clip: clip, diarizer: diarizer)
        #expect(labels.speakers == [1, 2, 3])
        #expect(labels.backgroundSpeakers == [3])
        #expect(labels.isBackground == [false, false, true])
        #expect(labels.diagnosticSummary.contains("1 background voice(s) with 1 utterance(s)"))
    }

    @Test("Without a presence policy nobody is background")
    func notJudged() async throws {
        let diarizer = ScriptedDiarizer([SpeakerTurn(speaker: 1, start: 0, end: 8), SpeakerTurn(speaker: 2, start: 8, end: 12)])
        let labels = try await SpeakerLabeler.label(utterances: utterances, clip: clip, diarizer: diarizer, presence: nil)
        #expect(labels.backgroundSpeakers.isEmpty)
        #expect(labels.isBackground == [false, false, false])
    }
}

@Suite("Alignment against the conversation's voices only")
struct SpeakerLabelerForegroundTests {
    private let origin = Date(timeIntervalSinceReferenceDate: 800_000_000)

    @Test("A quiet voice that talks on and on does not take the speaker from the conversation's utterances")
    func backgroundTalksOver() async throws {
        // Loud for 0–8 s (speakers 1 and 2), then quiet for 8–14 s where only voice 3 talks; voice 3
        // is also reported all through the first 8 s.
        let samples = (0 ..< 14 * 16000).map { index -> Int16 in Int16((index < 8 * 16000 ? 12000.0 : 600.0) * sin(Double(index) * 0.2)) }
        let clip = ConversationAudioBuffer.Clip(samples: samples, sampleRate: 16000, start: origin)
        let diarizer = ScriptedDiarizer([SpeakerTurn(speaker: 1, start: 0, end: 4), SpeakerTurn(speaker: 2, start: 4, end: 8),
                                         SpeakerTurn(speaker: 3, start: 1.9, end: 3.7), SpeakerTurn(speaker: 3, start: 5.9, end: 7.7),
                                         SpeakerTurn(speaker: 3, start: 8, end: 14)])
        let utterances = [(0.2, 3.8), (4.2, 7.8), (9.0, 13.0)].map { (start: origin.addingTimeInterval($0.0), end: origin.addingTimeInterval($0.1)) }
        let labels = try await SpeakerLabeler.label(utterances: utterances, clip: clip, diarizer: diarizer)
        #expect(labels.backgroundSpeakers == [3])
        #expect(labels.speakers == [1, 2, 3])
        #expect(labels.isBackground == [false, false, true])
        // Without the background rule the first two are two voices at once.
        let plain = try await SpeakerLabeler.label(utterances: utterances, clip: clip, diarizer: diarizer, presence: nil)
        #expect(plain.speakers[0] == nil && plain.speakers[1] == nil)
    }
}
