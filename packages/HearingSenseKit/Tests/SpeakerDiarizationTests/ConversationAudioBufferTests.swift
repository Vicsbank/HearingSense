import Foundation
import Testing
@testable import SpeakerDiarization

/// Writes a synthetic ramp (each sample's value is its position) at a made-up clock, so that every
/// sample read back can be checked against the time it was given.
private struct RampWriter {
    let buffer: ConversationAudioBuffer
    let rate: Double
    let origin = Date(timeIntervalSinceReferenceDate: 800_000_000)
    var written = 0
    var gapSeconds: TimeInterval = 0

    init(capacitySeconds: TimeInterval, rate: Double = 1000, enabled: Bool = true) {
        buffer = ConversationAudioBuffer(capacitySeconds: capacitySeconds)
        buffer.setEnabled(enabled)
        self.rate = rate
    }

    /// Time just after the newest sample.
    var now: Date { origin.addingTimeInterval(Double(written) / rate + gapSeconds) }

    mutating func write(_ count: Int) {
        let samples = (written ..< written + count).map { Float($0 % 30000) / 32767 }
        written += count
        samples.withUnsafeBufferPointer { buffer.append($0, sampleRate: rate, capturedAt: now) }
    }

    func value(at position: Int) -> Int16 { Int16(position % 30000) }
}

@Suite struct ConversationAudioBufferTests {
    @Test func returnsTheSamplesOfTheRequestedTimes() throws {
        var writer = RampWriter(capacitySeconds: 20)
        for _ in 0 ..< 50 { writer.write(100) } // 5 s
        let clip = try #require(writer.buffer.clip(from: writer.origin.addingTimeInterval(1), to: writer.origin.addingTimeInterval(3)))
        #expect(clip.samples.count == 2000)
        #expect(clip.sampleRate == 1000)
        #expect(abs(clip.start.timeIntervalSince(writer.origin) - 1) < 0.002)
        #expect(clip.samples.first == writer.value(at: 1000))
        #expect(clip.samples.last == writer.value(at: 2999))
    }

    @Test func requestIsLimitedToWhatIsBuffered() throws {
        var writer = RampWriter(capacitySeconds: 10)
        for _ in 0 ..< 150 { writer.write(100) } // 15 s into a 10 s ring: the first 5 s are gone
        let clip = try #require(writer.buffer.clip(from: writer.origin, to: writer.now.addingTimeInterval(60)))
        #expect(clip.samples.count == 10000)
        #expect(clip.samples.first == writer.value(at: 5000))
        #expect(clip.samples.last == writer.value(at: 14999))
        #expect(abs(clip.start.timeIntervalSince(writer.origin) - 5) < 0.002)
        #expect(writer.buffer.status.bufferedSeconds == 10)
        // Entirely before the buffered audio, or an empty span: nothing.
        #expect(writer.buffer.clip(from: writer.origin, to: writer.origin.addingTimeInterval(4)) == nil)
        #expect(writer.buffer.clip(from: writer.now, to: writer.now) == nil)
    }

    @Test func aBufferLongerThanTheRingKeepsItsNewestPart() throws {
        var writer = RampWriter(capacitySeconds: 10)
        writer.write(12000)
        let clip = try #require(writer.buffer.clip(from: .distantPast, to: .distantFuture))
        #expect(clip.samples.count == 10000)
        #expect(clip.samples.first == writer.value(at: 2000))
    }

    @Test func aPauseInCaptureIsSilenceAndOlderAudioKeepsItsTime() throws {
        var writer = RampWriter(capacitySeconds: 30)
        for _ in 0 ..< 20 { writer.write(100) } // 0 … 2 s
        writer.gapSeconds = 3 // nothing arrives for 3 s
        for _ in 0 ..< 20 { writer.write(100) } // 5 … 7 s
        let clip = try #require(writer.buffer.clip(from: writer.origin, to: writer.now))
        #expect(clip.samples.count == 7000)
        #expect(clip.samples[1999] == writer.value(at: 1999))
        #expect(clip.samples[2000 ..< 5000].allSatisfy { $0 == 0 })
        #expect(clip.samples[5000] == writer.value(at: 2000))
        #expect(abs(writer.buffer.status.gapSecondsFilled - 3) < 0.01)
    }

    @Test func ordinaryJitterOfArrivalIsNotAGap() {
        let buffer = ConversationAudioBuffer(capacitySeconds: 10)
        buffer.setEnabled(true)
        let origin = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let block = [Float](repeating: 0.25, count: 100)
        for index in 1 ... 30 {
            // Each buffer of 0.1 s arrives up to 80 ms late.
            let jitter = Double(index % 5) * 0.02
            block.withUnsafeBufferPointer { buffer.append($0, sampleRate: 1000, capturedAt: origin.addingTimeInterval(Double(index) * 0.1 + jitter)) }
        }
        #expect(buffer.status.gapSecondsFilled == 0)
        #expect(buffer.status.bufferedSeconds == 3)
    }

    @Test func aDisabledBufferHoldsNothing() {
        var writer = RampWriter(capacitySeconds: 10, enabled: false)
        writer.write(1000)
        #expect(writer.buffer.clip(from: .distantPast, to: .distantFuture) == nil)
        #expect(writer.buffer.status.bufferedSeconds == 0)
    }

    @Test func disablingAndClearingDeleteTheAudio() throws {
        var writer = RampWriter(capacitySeconds: 10)
        writer.write(3000)
        writer.buffer.clear()
        #expect(writer.buffer.clip(from: .distantPast, to: .distantFuture) == nil)
        // What is written afterwards starts a fresh ring: none of the old samples comes back.
        writer.write(500)
        let clip = try #require(writer.buffer.clip(from: .distantPast, to: .distantFuture))
        #expect(clip.samples.count == 500)
        #expect(clip.samples.first == writer.value(at: 3000))
        writer.buffer.setEnabled(false)
        #expect(writer.buffer.clip(from: .distantPast, to: .distantFuture) == nil)
        writer.buffer.setEnabled(true)
        #expect(writer.buffer.clip(from: .distantPast, to: .distantFuture) == nil)
    }

    @Test func aNewSampleRateStartsOver() throws {
        let buffer = ConversationAudioBuffer(capacitySeconds: 10)
        buffer.setEnabled(true)
        let origin = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let block = [Float](repeating: 0.5, count: 1000)
        block.withUnsafeBufferPointer { buffer.append($0, sampleRate: 1000, capturedAt: origin.addingTimeInterval(1)) }
        block.withUnsafeBufferPointer { buffer.append($0, sampleRate: 2000, capturedAt: origin.addingTimeInterval(1.5)) }
        let clip = try #require(buffer.clip(from: .distantPast, to: .distantFuture))
        #expect(clip.sampleRate == 2000)
        #expect(clip.samples.count == 1000)
        #expect(buffer.status.resets == 1)
    }

    @Test func samplesAreClampedAndNotANumberIsSilence() throws {
        let buffer = ConversationAudioBuffer(capacitySeconds: 10)
        buffer.setEnabled(true)
        let values: [Float] = [2, -2, .nan, 0.5, -1, 1]
        values.withUnsafeBufferPointer { buffer.append($0, sampleRate: 1000, capturedAt: .now) }
        let clip = try #require(buffer.clip(from: .distantPast, to: .distantFuture))
        #expect(clip.samples == [32767, -32768, 0, 16384, -32767, 32767])
    }

    @Test func capacityIsBounded() {
        #expect(ConversationAudioBuffer(capacitySeconds: 100_000).status.capacitySeconds == 330)
        #expect(ConversationAudioBuffer(capacitySeconds: 0).status.capacitySeconds == 10)
        // 140 s at 48 kHz: 13.4 MB.
        let buffer = ConversationAudioBuffer(capacitySeconds: 140)
        buffer.setEnabled(true)
        [Float](repeating: 0, count: 480).withUnsafeBufferPointer { buffer.append($0, sampleRate: 48000, capturedAt: .now) }
        #expect(buffer.status.memoryBytes == 140 * 48000 * 2)
    }
}
