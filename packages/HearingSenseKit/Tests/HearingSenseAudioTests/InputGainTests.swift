import Foundation
import Testing
@testable import HearingSenseAudio

@Suite("Fixed input gain")
struct InputGainTests {
    @Test("Quiet samples are multiplied by the same factor, so level differences stay")
    func linearBelowTheKnee() {
        let gain = InputGain(decibels: 18)
        #expect(abs(gain.factor - 7.943) < 0.01)
        let near = gain.applied(to: 0.01), far = gain.applied(to: 0.004)
        #expect(abs(near - 0.07943) < 1e-4)
        #expect(abs(20 * log10(near / far) - 20 * log10(0.01 / 0.004)) < 1e-3)
        #expect(gain.applied(to: -0.01) == -near)
    }

    @Test("Loud samples bend below full scale, in order and never past it")
    func softLimit() {
        let gain = InputGain(decibels: 18)
        let values = [Float(0.07), 0.1, 0.2, 0.5, 1.0].map(gain.applied(to:))
        #expect(values == values.sorted())
        #expect(values.allSatisfy { $0 > 0.5 && $0 <= 1 })
        #expect(values[0] < 0.6 && values[1] < 0.8)
        #expect(gain.applied(to: -1) >= -1)
    }

    @Test("No gain changes nothing")
    func identity() {
        var samples: [Float] = [0.9, -0.3, 0]
        samples.withUnsafeMutableBufferPointer { InputGain.none.apply(to: $0) }
        #expect(samples == [0.9, -0.3, 0])
    }
}
