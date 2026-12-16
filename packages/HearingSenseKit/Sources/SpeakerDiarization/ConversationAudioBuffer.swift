import AVFAudio
import Foundation
import HearingSenseAudio
import os

/// The recent microphone audio behind a requested summary: a bounded ring in memory (mono, 16-bit,
/// at the input sample rate), addressed by wall-clock time like the buffered utterances.
///
/// Why it exists: who spoke when is worked out only when the user asks for a summary, from the
/// audio of the speech that summary covers. So that audio has to be still there, for as long as
/// the transcribed text is (`ConversationBufferPolicy.retention`). Nothing is analysed while
/// listening; this class only copies samples.
///
/// Privacy rules, the same as for the temporary text:
/// - it holds audio only while it is enabled (the user's "Transcribe nearby speech" switch, during
///   a listening session); disabling or `clear()` zeroes the memory at once;
/// - audio older than the capacity is overwritten by what comes in; nothing here touches the disk.
///   Only the stretch a summary was written from is handed out (`clip`) to be saved with it.
///
/// Time: the newest sample is placed at the arrival time of its buffer, earlier samples by the
/// sample rate. An arrival much later than the previous buffer's end (capture paused, the app
/// suspended) is a gap and is filled with silence, so that older audio keeps its time. This is the
/// mapping `PreRollAudioBuffer.date(forAudioTime:)` uses for the utterances' times.
///
/// Real-time notes: `append` takes an unfair lock for a bounded copy and allocates only when the
/// sample rate changes (once per route).
public final class ConversationAudioBuffer: Sendable {
    /// A stretch of the buffered audio, copied out.
    public struct Clip: Sendable, Equatable {
        public var samples: [Int16]
        public var sampleRate: Double
        /// Wall-clock time of the first sample.
        public var start: Date

        public init(samples: [Int16], sampleRate: Double, start: Date) {
            self.samples = samples
            self.sampleRate = sampleRate
            self.start = start
        }

        public var duration: TimeInterval { sampleRate > 0 ? Double(samples.count) / sampleRate : 0 }
        public var end: Date { start.addingTimeInterval(duration) }
    }

    public struct Status: Hashable, Sendable {
        public var isEnabled = false
        public var capacitySeconds: TimeInterval = 0
        public var sampleRate: Double = 0
        public var bufferedSeconds: TimeInterval = 0
        public var gapSecondsFilled: TimeInterval = 0
        public var resets = 0
        public var memoryBytes: Int { Int(capacitySeconds * sampleRate) * MemoryLayout<Int16>.size }
    }

    private struct State {
        var isEnabled = false
        var capacitySeconds: TimeInterval
        var sampleRate: Double = 0
        var storage: [Int16] = []
        /// Frames written since the ring was (re)started; the newest sample is `nextFrame - 1`.
        var nextFrame: Int64 = 0
        /// Wall-clock time just after the newest sample.
        var endDate: Date?
        var gapFrames: Int64 = 0
        var resets = 0

        var bufferedFrames: Int64 { min(nextFrame, Int64(storage.count)) }
    }

    public static let capacityRange: ClosedRange<TimeInterval> = 10 ... 330
    /// A buffer arriving this much later than the previous one ended is a gap.
    static let gapTolerance: TimeInterval = 0.5

    private let state: OSAllocatedUnfairLock<State>

    /// - Parameter capacitySeconds: how much audio is kept (clamped to `capacityRange`).
    public init(capacitySeconds: TimeInterval) {
        state = OSAllocatedUnfairLock(initialState: State(capacitySeconds: Self.clamp(capacitySeconds)))
    }

    private static func clamp(_ seconds: TimeInterval) -> TimeInterval {
        min(max(seconds, capacityRange.lowerBound), capacityRange.upperBound)
    }

    // MARK: - Writer (audio tap thread)

    /// Appends mono samples (-1 … 1) that ended arriving at `capturedAt`.
    public func append(_ samples: UnsafeBufferPointer<Float>, sampleRate: Double, capturedAt: Date) {
        guard !samples.isEmpty, sampleRate > 0 else { return }
        state.withLockUnchecked { state in
            guard state.isEnabled else { return }
            if state.sampleRate != sampleRate || state.storage.isEmpty {
                Self.restart(&state, sampleRate: sampleRate)
            }
            let capacity = Int64(state.storage.count)
            guard capacity > 0 else { return }
            if let endDate = state.endDate {
                let expected = endDate.addingTimeInterval(Double(samples.count) / sampleRate)
                let late = capturedAt.timeIntervalSince(expected)
                if late > Self.gapTolerance {
                    let gap = Int64((late * sampleRate).rounded())
                    Self.write(&state, count: Int(min(gap, capacity)), skipping: gap, from: nil)
                    state.gapFrames += gap
                }
            }
            let drop = max(samples.count - Int(capacity), 0)
            Self.write(&state, count: samples.count - drop, skipping: Int64(samples.count), from: samples.baseAddress! + drop)
            state.endDate = capturedAt
        }
    }

    private static func restart(_ state: inout State, sampleRate: Double) {
        let frames = max(Int((state.capacitySeconds * sampleRate).rounded()), 1)
        if state.storage.count == frames {
            state.storage.withUnsafeMutableBufferPointer { $0.update(repeating: 0) }
        } else {
            state.storage = [Int16](repeating: 0, count: frames)
        }
        if state.sampleRate != 0 { state.resets += 1 }
        state.sampleRate = sampleRate
        state.nextFrame = 0
        state.endDate = nil
    }

    /// Advances the ring by `skipping` frames and writes the last `count` of them (zeros when
    /// `source` is nil).
    private static func write(_ state: inout State, count: Int, skipping: Int64, from source: UnsafePointer<Float>?) {
        let first = state.nextFrame + skipping - Int64(count)
        state.nextFrame += skipping
        guard count > 0 else { return }
        state.storage.withUnsafeMutableBufferPointer { ring in
            let capacity = ring.count
            var position = Int(first % Int64(capacity))
            if let source {
                for index in 0 ..< count {
                    let scaled = (source[index] * 32767).rounded()
                    ring[position] = Int16(max(-32768, min(32767, scaled.isFinite ? scaled : 0)))
                    position += 1
                    if position == capacity { position = 0 }
                }
            } else {
                for _ in 0 ..< count {
                    ring[position] = 0
                    position += 1
                    if position == capacity { position = 0 }
                }
            }
        }
    }

    // MARK: - Reader

    /// The audio between two wall-clock times, limited to what is still buffered. Nil when
    /// nothing of that stretch is there.
    public func clip(from start: Date, to end: Date) -> Clip? {
        state.withLock { state in
            guard state.isEnabled, state.sampleRate > 0, let endDate = state.endDate, end > start else { return nil }
            let rate = state.sampleRate
            func frame(_ date: Date) -> Int64 { state.nextFrame + Int64((date.timeIntervalSince(endDate) * rate).rounded()) }
            let oldest = state.nextFrame - state.bufferedFrames
            let first = max(frame(start), oldest)
            let last = min(frame(end), state.nextFrame)
            guard last > first else { return nil }
            let count = Int(last - first)
            let capacity = state.storage.count
            let offset = Int(first % Int64(capacity))
            let head = min(count, capacity - offset)
            let samples = [Int16](unsafeUninitializedCapacity: count) { destination, initialized in
                state.storage.withUnsafeBufferPointer { ring in
                    destination.baseAddress!.initialize(from: ring.baseAddress! + offset, count: head)
                    if count > head { (destination.baseAddress! + head).initialize(from: ring.baseAddress!, count: count - head) }
                }
                initialized = count
            }
            return Clip(samples: samples, sampleRate: rate,
                        start: endDate.addingTimeInterval(Double(first - state.nextFrame) / rate))
        }
    }

    public var status: Status {
        state.withLock { state in
            Status(isEnabled: state.isEnabled, capacitySeconds: state.capacitySeconds, sampleRate: state.sampleRate,
                   bufferedSeconds: state.sampleRate > 0 ? Double(state.bufferedFrames) / state.sampleRate : 0,
                   gapSecondsFilled: state.sampleRate > 0 ? Double(state.gapFrames) / state.sampleRate : 0,
                   resets: state.resets)
        }
    }

    // MARK: - Control

    /// A disabled buffer drops incoming audio and holds none.
    public func setEnabled(_ isEnabled: Bool) {
        state.withLock { state in
            state.isEnabled = isEnabled
            if !isEnabled { Self.wipe(&state) }
        }
    }

    /// Zeroes and forgets all buffered audio.
    public func clear() {
        state.withLock { Self.wipe(&$0) }
    }

    private static func wipe(_ state: inout State) {
        state.storage.withUnsafeMutableBufferPointer { $0.update(repeating: 0) }
        state.nextFrame = 0
        state.endDate = nil
        state.gapFrames = 0
    }
}

/// Feeds `ConversationAudioBuffer` from the shared microphone stream (channel 0). Attach with
/// `MicrophoneCapture.addConsumer(_:)`; no second capture is opened.
public final class ConversationAudioTap: AudioStreamConsumer {
    public let buffer: ConversationAudioBuffer

    public init(buffer: ConversationAudioBuffer) {
        self.buffer = buffer
    }

    public func captureDidStart(format: AVAudioFormat) {}

    public func captureDidReceive(_ buffer: AVAudioPCMBuffer, at time: AVAudioTime) {
        guard let channels = buffer.floatChannelData, buffer.frameLength > 0 else { return }
        let frames = Int(buffer.frameLength)
        // Interleaved multichannel input is not produced by AVAudioEngine's input node; skipped
        // rather than handled with an allocation on the tap thread.
        guard !(buffer.format.isInterleaved && buffer.format.channelCount > 1) else { return }
        self.buffer.append(UnsafeBufferPointer(start: channels[0], count: frames), sampleRate: buffer.format.sampleRate,
                           capturedAt: .now)
    }

    public func captureDidStop() {}
}
