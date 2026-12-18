import Foundation

/// A fixed gain for microphone audio taken without the system's automatic gain (measurement
/// mode), with a soft limit near full scale.
///
/// Why fixed: automatic gain turns quiet stretches up, which takes away the level difference
/// between the people talking next to the phone and a voice across the room (iPhone 17: 8.5 dB
/// of 10 left in measurement mode, 4.8 dB in the default mode; docs/DIARIZATION_V2_NOTES.md).
/// Without any gain the input is about 18 dB quieter than in the default mode, below what the
/// quiet threshold, the sound classifier and the speech recognizer were tuned on. A constant
/// factor brings the level back and keeps every level difference.
///
/// Samples up to `knee` of full scale are only multiplied. Above it the curve bends and never
/// reaches full scale, so a loud sound (a siren close by) is compressed, not clipped.
public struct InputGain: Hashable, Sendable {
    public var decibels: Double
    /// Share of full scale up to which the gain is linear.
    public var knee: Float

    public init(decibels: Double, knee: Float = 0.5) {
        self.decibels = decibels
        self.knee = min(max(knee, 0.05), 0.95)
    }

    public static let none = InputGain(decibels: 0)

    public var isIdentity: Bool { decibels == 0 }
    public var factor: Float { Float(pow(10, decibels / 20)) }

    public func applied(to sample: Float) -> Float {
        let value = sample * factor
        let magnitude = abs(value)
        guard magnitude > knee else { return value }
        let room = 1 - knee
        let limited = knee + room * tanh((magnitude - knee) / room)
        return value < 0 ? -limited : limited
    }

    public func apply(to samples: UnsafeMutableBufferPointer<Float>) {
        guard !isIdentity else { return }
        for index in samples.indices { samples[index] = applied(to: samples[index]) }
    }
}
