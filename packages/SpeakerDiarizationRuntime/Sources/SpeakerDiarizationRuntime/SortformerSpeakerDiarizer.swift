import CoreML
import FluidAudio
import Foundation
import SpeakerDiarization

/// NVIDIA Streaming Sortformer (four speaker slots, end to end, no clustering) as Core ML models
/// through FluidAudio, run over a finished piece of audio. For comparison with
/// `FluidAudioDiarizer`; not used by the app.
///
/// Network: none. The compiled model is loaded from `modelURL`; FluidAudio's downloader is never
/// called.
public actor SortformerSpeakerDiarizer: SpeakerDiarizing {
    public enum Mode: String, Sendable {
        /// `SortformerOffline_v2.1`: whole 30.72 s windows, stitched.
        case offline
        /// `SortformerNvidiaHigh_v2.1`: the streaming model with its largest context.
        case highContext = "high-context"
    }

    public enum Failure: Error, Equatable {
        case modelMissing
    }

    public let modelURL: URL
    public let mode: Mode
    public let computeUnits: MLComputeUnits
    private var offline: OfflineBox?
    private var streaming: StreamingBox?

    public init(modelURL: URL, mode: Mode, computeUnits: MLComputeUnits = .all) {
        self.modelURL = modelURL
        self.mode = mode
        self.computeUnits = computeUnits
    }

    public func prepare() async throws {
        guard offline == nil, streaming == nil else { return }
        guard FileManager.default.fileExists(atPath: modelURL.path) else { throw Failure.modelMissing }
        let options = MLModelConfiguration()
        options.computeUnits = computeUnits
        switch mode {
        case .offline:
            let configuration = OfflineSortformerConfig(precision: .palettized)
            let diarizer = OfflineSortformerDiarizer(config: configuration)
            diarizer.initialize(models: try OfflineSortformerModels(config: configuration,
                                                                    main: try MLModel(contentsOf: modelURL, configuration: options)))
            offline = OfflineBox(diarizer: diarizer)
        case .highContext:
            var configuration = SortformerConfig.highContextV2_1
            configuration.precision = .palettized
            let diarizer = SortformerDiarizer(config: configuration)
            diarizer.initialize(models: try SortformerModels(config: configuration,
                                                             main: try MLModel(contentsOf: modelURL, configuration: options)))
            streaming = StreamingBox(diarizer: diarizer)
        }
    }

    public func diarize(_ samples: [Float]) async throws -> [SpeakerTurn] {
        try await prepare()
        let segments: [(label: Int, start: TimeInterval, end: TimeInterval)]
        if let offline {
            segments = try offline.segments(samples)
        } else if let streaming {
            segments = try streaming.segments(samples)
        } else {
            return []
        }
        return SpeakerTurns.numbered(segments, minimumDuration: 0.05)
    }

    public func release() async {
        // The diarizer's own clean-up drops the Core ML models and its buffers; without it they
        // stayed in memory after the references here were gone.
        streaming?.diarizer.cleanup()
        offline = nil
        streaming = nil
    }

    private static func segments(of timeline: DiarizerTimeline) -> [(label: Int, start: TimeInterval, end: TimeInterval)] {
        timeline.speakers.flatMap { index, speaker in
            speaker.finalizedSegments.map { (label: index, start: TimeInterval($0.startTime), end: TimeInterval($0.endTime)) }
        }.sorted { $0.start < $1.start }
    }

    /// FluidAudio's diarizers lock internally; this actor runs one request at a time.
    private struct OfflineBox: @unchecked Sendable {
        let diarizer: OfflineSortformerDiarizer
        func segments(_ samples: [Float]) throws -> [(label: Int, start: TimeInterval, end: TimeInterval)] {
            SortformerSpeakerDiarizer.segments(of: try diarizer.processComplete(samples))
        }
    }

    private struct StreamingBox: @unchecked Sendable {
        let diarizer: SortformerDiarizer
        func segments(_ samples: [Float]) throws -> [(label: Int, start: TimeInterval, end: TimeInterval)] {
            diarizer.reset()
            return SortformerSpeakerDiarizer.segments(of: try diarizer.processComplete(samples))
        }
    }
}
