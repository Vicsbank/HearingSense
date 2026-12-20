import AVFAudio
import Foundation

/// Who said each utterance of an excerpt, worked out from its audio.
public struct SpeakerLabels: Sendable, Equatable {
    /// One per utterance, in the order given.
    public var assignments: [SpeakerAssignment]
    /// Who spoke when, in seconds since the reference date (wall clock), so that a later analysis
    /// of the same conversation can keep the numbers (`SpeakerContinuity`).
    public var turns: [SpeakerTurn]
    public var audioSeconds: TimeInterval
    /// Wall time the analysis took (resampling and the diarizer).
    public var processingSeconds: TimeInterval
    /// Voices that are probably not part of the conversation (much quieter than its loudest
    /// voice: someone across the room). Their utterances are left out of the summary.
    public var backgroundSpeakers: Set<Int>
    /// Per utterance: where the speaker changes inside it (word ranges; empty: not cut).
    public var pieces: [[SpeakerAligner.Piece]]
    /// The listener's own voice, where an enrollment recording was given and heard in this stretch.
    public var listener: Int?

    public init(assignments: [SpeakerAssignment], turns: [SpeakerTurn], audioSeconds: TimeInterval, processingSeconds: TimeInterval,
                backgroundSpeakers: Set<Int> = [], pieces: [[SpeakerAligner.Piece]] = [], listener: Int? = nil)
    {
        self.pieces = pieces
        self.listener = listener
        self.backgroundSpeakers = backgroundSpeakers
        self.assignments = assignments
        self.turns = turns
        self.audioSeconds = audioSeconds
        self.processingSeconds = processingSeconds
    }

    public var speakers: [Int?] { assignments.map(\.speaker) }
    /// Per utterance: said by a background voice.
    public var isBackground: [Bool] { assignments.map { $0.speaker.map(backgroundSpeakers.contains) ?? false } }
    public var speakerCount: Int { SpeakerTurns.speakers(in: turns).count }
    public var assignedCount: Int { assignments.count(where: { $0.outcome == .assigned }) }

    /// Counts and timings only: safe to log (no audio, no text).
    public var diagnosticSummary: String {
        let mixed = assignments.count(where: { $0.outcome == .mixedSpeakers })
        let silent = assignments.count(where: { $0.outcome == .noSpeakerHeard })
        return "\(speakerCount) speaker(s), \(turns.count) turn(s), \(assignedCount) of \(assignments.count) utterance(s) assigned"
            + " (\(mixed) mixed, \(silent) without a speaker), "
            + "\(backgroundSpeakers.count) background voice(s) with \(isBackground.count(where: { $0 })) utterance(s), "
            + "\(Self.format(SpeakerTurns.overlapSeconds(turns))) s of overlapping talk, audio \(Self.format(audioSeconds)) s, "
            + "analysis \(Self.format(processingSeconds)) s"
    }

    private static func format(_ seconds: TimeInterval) -> String { String(format: "%.1f", seconds) }
}

/// The step between "the user asked for a summary" and the recap: diarize the excerpt's audio and
/// give each utterance its speaker.
public enum SpeakerLabeler {
    public enum Failure: Error, Equatable {
        /// Too little audio of the excerpt is still in memory.
        case audioTooShort
        case conversionFailed
    }

    /// Less audio than this is not analysed.
    public static let minimumAudioSeconds: TimeInterval = 3

    /// - Parameters:
    ///   - utterances: wall-clock start and end of each utterance of the excerpt.
    ///   - words: per utterance, when each of its words was spoken (empty where unknown; an empty
    ///     array for "no word times at all"). With word times the alignment votes word by word.
    ///   - clip: the buffered audio of that stretch (`ConversationAudioBuffer.clip`).
    ///   - enrollment: a recording of the listener's own voice at `SpeakerDiarizationAudio.sampleRate`
    ///     (empty: none); the voice it matches is reported as `listener`.
    ///   - earlier: turns of an earlier analysis of this conversation (seconds since the reference
    ///     date); their speaker numbers are kept where the audio overlaps.
    public static func label(utterances: [(start: Date, end: Date)], words: [[DateInterval]] = [],
                             clip: ConversationAudioBuffer.Clip,
                             diarizer: any SpeakerDiarizing, earlier: [SpeakerTurn] = [],
                             policy: SpeakerAlignmentPolicy = .standard,
                             presence: SpeakerPresence.Policy? = .standard,
                             enrollment: [Float] = []) async throws -> SpeakerLabels
    {
        guard clip.duration >= minimumAudioSeconds else { throw Failure.audioTooShort }
        let began = ContinuousClock.now
        let samples = try AudioResampler.resampled(clip.samples, from: clip.sampleRate, to: SpeakerDiarizationAudio.sampleRate)
        try Task.checkCancellation()
        let heard = try await EnrolledVoice.diarize(samples, enrollment: enrollment, diarizer: diarizer)
        let relative = heard.turns
        let offset = clip.start.timeIntervalSinceReferenceDate
        var turns = relative.map { SpeakerTurn(speaker: $0.speaker, start: $0.start + offset, end: $0.end + offset) }
        turns = SpeakerContinuity.renumbered(turns, matching: earlier)
        let spans = utterances.map { (start: $0.start.timeIntervalSinceReferenceDate, end: $0.end.timeIntervalSinceReferenceDate) }
        let wordSpans = words.map { $0.map { (start: $0.start.timeIntervalSinceReferenceDate, end: $0.end.timeIntervalSinceReferenceDate) } }
        // The listener's number after the renumbering (turns keep their order).
        let listener = heard.listener.flatMap { number in relative.firstIndex { $0.speaker == number } }.map { turns[$0].speaker }
        // Voices much quieter than the loudest one of this stretch (nil: not judged).
        var background: Set<Int> = []
        if let presence {
            let local = turns.map { SpeakerTurn(speaker: $0.speaker, start: $0.start - offset, end: $0.end - offset) }
            background = SpeakerPresence.background(
                SpeakerPresence.levels(samples: samples, sampleRate: SpeakerDiarizationAudio.sampleRate, turns: local, policy: presence),
                policy: presence)
            // The listener is part of the conversation, however quietly the microphone hears them.
            if let listener { background.remove(listener) }
        }
        let (assignments, pieces) = align(utterances: spans, words: wordSpans, turns: turns, background: background, policy: policy)
        let elapsed = began.duration(to: .now)
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        return SpeakerLabels(assignments: assignments, turns: turns, audioSeconds: clip.duration, processingSeconds: seconds,
                             backgroundSpeakers: background, pieces: pieces, listener: listener)
    }
}

extension SpeakerLabeler {
    /// The speaker of each utterance and the cuts inside it, from finished turns (seconds on one
    /// clock for utterances, words and turns). Also used by the Mac evaluation tools, which read
    /// the turns of a diarization run from a file.
    ///
    /// An utterance of a background voice keeps that voice (it is left out later). Everything
    /// else is aligned against the conversation's voices alone: a distant voice that talks on
    /// and on would otherwise make the conversation's words look like two people at once.
    public static func align(utterances spans: [(start: TimeInterval, end: TimeInterval)],
                             words wordSpans: [[(start: TimeInterval, end: TimeInterval)]], turns: [SpeakerTurn],
                             background: Set<Int>, policy: SpeakerAlignmentPolicy = .standard)
        -> (assignments: [SpeakerAssignment], pieces: [[SpeakerAligner.Piece]])
    {
        let all = SpeakerAligner.assign(utterances: spans, words: wordSpans, turns: turns, policy: policy)
        let front = background.isEmpty ? turns : turns.filter { !background.contains($0.speaker) }
        let assignments = background.isEmpty ? all : zip(all, SpeakerAligner.assign(utterances: spans, words: wordSpans, turns: front,
                                                                                    policy: policy))
            .map { whole, conversation in whole.speaker.map(background.contains) == true ? whole : conversation }
        let pieces = spans.indices.map { index in
            index < wordSpans.count ? SpeakerAligner.pieces(words: wordSpans[index], turns: front, policy: policy) : []
        }
        return (assignments, pieces)
    }
}

/// Sample-rate conversion of a whole clip (off the audio thread).
public enum AudioResampler {
    /// 16-bit mono at `rate` to Float32 mono (-1 … 1) at `target`.
    public static func resampled(_ samples: [Int16], from rate: Double, to target: Double) throws -> [Float] {
        guard !samples.isEmpty, rate > 0, target > 0 else { return [] }
        if rate == target { return samples.map { Float($0) / 32768 } }
        guard let source = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: rate, channels: 1, interleaved: false),
              let destination = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: target, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: source, to: destination),
              let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(samples.count))
        else { throw SpeakerLabeler.Failure.conversionFailed }
        input.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { input.int16ChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        let capacity = AVAudioFrameCount((Double(samples.count) * target / rate).rounded(.up)) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: destination, frameCapacity: capacity) else {
            throw SpeakerLabeler.Failure.conversionFailed
        }
        // The input block is called synchronously inside `convert`; the flag is only touched there.
        nonisolated(unsafe) var isConsumed = false
        nonisolated(unsafe) let whole = input
        var problem: NSError?
        let status = converter.convert(to: output, error: &problem) { _, inputStatus in
            if isConsumed {
                inputStatus.pointee = .endOfStream
                return nil
            }
            isConsumed = true
            inputStatus.pointee = .haveData
            return whole
        }
        guard status != .error, problem == nil, let channel = output.floatChannelData else {
            throw SpeakerLabeler.Failure.conversionFailed
        }
        return Array(UnsafeBufferPointer(start: channel[0], count: Int(output.frameLength)))
    }
}
