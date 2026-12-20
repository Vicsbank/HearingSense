import Foundation

/// The listener's own voice as one embedding vector, and the comparison of other speech with it.
///
/// The second way of recognizing the listener (the first, `EnrolledVoice`, puts the enrollment
/// recording in front of the audio and lets the diarizer's clustering decide). Here a short
/// recording of the listener is turned into one voice embedding once; later each diarized voice,
/// or each utterance, is embedded the same way and compared by cosine similarity. The decision is
/// only "the listener" or "someone else": other voices are not told apart. The embedding comes
/// from the diarization models already in the app (`FluidAudioDiarizer.embeddings`); nothing here
/// knows the model. A vector of numbers, not audio: the enrollment recording need not be kept.
public enum VoicePrint {
    /// Cosine similarity of two embeddings; 0 when one is empty or they differ in length.
    public static func similarity(_ a: [Float], _ b: [Float]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot = 0.0, left = 0.0, right = 0.0
        for (x, y) in zip(a, b) {
            dot += Double(x) * Double(y)
            left += Double(x) * Double(x)
            right += Double(y) * Double(y)
        }
        return left > 0 && right > 0 ? dot / (left.squareRoot() * right.squareRoot()) : 0
    }

    /// The mean of unit-length copies of `vectors`, weighted (by the seconds each stands for).
    public static func mean(_ vectors: [[Float]], weights: [Double]) -> [Float] {
        guard let size = vectors.first(where: { !$0.isEmpty })?.count else { return [] }
        var sum = [Double](repeating: 0, count: size)
        for (vector, weight) in zip(vectors, weights) where vector.count == size {
            let norm = vector.reduce(0.0) { $0 + Double($1) * Double($1) }.squareRoot()
            guard norm > 0 else { continue }
            for index in 0 ..< size { sum[index] += Double(vector[index]) / norm * weight }
        }
        return sum.map(Float.init)
    }

    /// The stretches where each voice talks alone for at least `minimum` seconds.
    public static func soloSpans(of turns: [SpeakerTurn], minimum: TimeInterval = 0.8) -> [Int: [(start: TimeInterval, end: TimeInterval)]] {
        var spans: [Int: [(start: TimeInterval, end: TimeInterval)]] = [:]
        for piece in SpeakerTurns.activity(turns) where piece.speakers.count == 1 && piece.end - piece.start >= minimum {
            spans[piece.speakers.first!, default: []].append((piece.start, piece.end))
        }
        return spans
    }

    /// The voice that is the listener: the one most like the enrollment, when it is at least
    /// `threshold` like it and `margin` more like it than the next voice. nil: none is.
    public static func listener(similarities: [Int: Double], threshold: Double, margin: Double = 0.05) -> Int? {
        let ordered = similarities.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        guard let best = ordered.first, best.value >= threshold else { return nil }
        if ordered.count > 1, best.value - ordered[1].value < margin { return nil }
        return best.key
    }
}
