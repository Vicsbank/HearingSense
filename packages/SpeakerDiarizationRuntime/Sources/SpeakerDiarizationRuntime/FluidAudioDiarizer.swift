import CoreML
import FluidAudio
import Foundation
import SpeakerDiarization

/// Offline speaker diarization with FluidAudio's `OfflineDiarizerManager`: the pyannote
/// speaker-diarization-community-1 pipeline as Core ML models (powerset segmentation in 10 s
/// windows, WeSpeaker embeddings, VBx clustering over the whole clip).
///
/// Why this pipeline: it reads a finished piece of audio and clusters all of it at once, which is
/// what a requested summary has (the streaming diarizers of FluidAudio decide as audio arrives and
/// are for live labels); it has no fixed number of speakers; its segmentation model marks two
/// people talking at once, and the output keeps both (`exclusiveSegments` off), so that the
/// alignment can see overlapping talk and refuse to name a speaker there.
///
/// Network: none. The models are loaded from `modelsDirectory` with Core ML directly; FluidAudio's
/// downloader (`OfflineDiarizerModels.load`, `prepareModels`) is never called. A missing file is an
/// error (`modelsMissing`), not a download.
public actor FluidAudioDiarizer: SpeakerDiarizing {
    public enum Failure: Error, Equatable {
        case modelsMissing(String)
        case invalidParameters
    }

    /// The four compiled models and the PLDA parameters, as tools/prepare_diarization_models.py
    /// writes them.
    public static let requiredFiles = ["Segmentation.mlmodelc", "FBank.mlmodelc", "Embedding.mlmodelc", "PldaRho.mlmodelc",
                                       "plda-parameters.json"]

    public struct Configuration: Sendable {
        /// Upper bound of the number of speakers looked for. nil: no bound.
        public var maximumSpeakers: Int?
        /// Speech of one speaker inside a window shorter than this gets no voice embedding.
        /// nil: FluidAudio's preset (1 s). 0 keeps short interjections, which lowered the error
        /// on a real meeting excerpt with crosstalk (Mac, AMI ES2004a: 30.2 % to 26.9 %).
        public var minimumSegmentSeconds: Double? = 0
        /// VBx warm-start parameters; nil: the preset (0.07 and 0.8). A larger Fa keeps more
        /// voices apart: 0.15 found one more speaker in both real meeting excerpts (Mac, AMI
        /// ES2004a: 16.5 % to 14.2 % and 26.9 % to 24.8 %); 0.5 found six where there were four.
        /// The clustering threshold below made no consistent difference between 0.2 and 0.6.
        public var warmStartFa: Double? = 0.15
        public var warmStartFb: Double?
        /// Step between segmentation windows as a share of the 10 s window. FluidAudio's default
        /// is 0.2; 0.1 is the reference pipeline's (about twice the work).
        public var stepRatio = 0.2
        /// Cut distance of the clustering's first pass (larger: voices are merged more readily,
        /// fewer speakers). nil: FluidAudio's community-1 preset (0.6).
        public var clusteringThreshold: Double?
        /// Core ML compute units of the segmentation and embedding models.
        public var computeUnits = MLComputeUnits.all

        public init() {}
    }

    public let modelsDirectory: URL
    public let configuration: Configuration
    private var manager: ManagerBox?
    /// Seconds the last `prepare` took to load the models (0 when they were already loaded).
    public private(set) var lastLoadSeconds: TimeInterval = 0

    public init(modelsDirectory: URL, configuration: Configuration = Configuration()) {
        self.modelsDirectory = modelsDirectory
        self.configuration = configuration
    }

    /// Whether every model file is in `directory`.
    public static func hasModels(in directory: URL) -> Bool {
        requiredFiles.allSatisfy { FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) }
    }

    public var isLoaded: Bool { manager != nil }

    public func prepare() async throws {
        guard manager == nil else { lastLoadSeconds = 0; return }
        let began = Date()
        for name in Self.requiredFiles where !FileManager.default.fileExists(atPath: modelsDirectory.appendingPathComponent(name).path) {
            throw Failure.modelsMissing(name)
        }
        func model(_ name: String, units: MLComputeUnits) throws -> MLModel {
            let options = MLModelConfiguration()
            options.computeUnits = units
            return try MLModel(contentsOf: modelsDirectory.appendingPathComponent(name), configuration: options)
        }
        let models = OfflineDiarizerModels(
            segmentationModel: try model("Segmentation.mlmodelc", units: configuration.computeUnits),
            // FluidAudio keeps the filterbank frontend on the CPU (it is fastest there).
            fbankModel: try model("FBank.mlmodelc", units: .cpuOnly),
            embeddingModel: try model("Embedding.mlmodelc", units: configuration.computeUnits),
            pldaRhoModel: try model("PldaRho.mlmodelc", units: configuration.computeUnits),
            pldaPsi: try Self.pldaPsi(from: modelsDirectory.appendingPathComponent("plda-parameters.json")),
            compilationDuration: 0)
        var settings = OfflineDiarizerConfig.default
        settings.segmentation.stepRatio = configuration.stepRatio
        // Both speakers of overlapping talk stay in the output.
        settings.postProcessing.exclusiveSegments = false
        if let threshold = configuration.clusteringThreshold { settings.clustering.threshold = threshold }
        if let seconds = configuration.minimumSegmentSeconds { settings.embedding.minSegmentDurationSeconds = seconds }
        if let value = configuration.warmStartFa { settings.clustering.warmStartFa = value }
        if let value = configuration.warmStartFb { settings.clustering.warmStartFb = value }
        if let maximum = configuration.maximumSpeakers { settings = settings.withSpeakers(max: maximum) }
        try settings.validate()
        let manager = OfflineDiarizerManager(config: settings)
        manager.initialize(models: models)
        self.manager = ManagerBox(manager: manager)
        lastLoadSeconds = Date().timeIntervalSince(began)
    }

    public func diarize(_ samples: [Float]) async throws -> [SpeakerTurn] {
        try await prepare()
        guard let manager else { return [] }
        let result = try await manager.process(samples)
        return SpeakerTurns.numbered(result.segments.map {
            (label: $0.speakerId, start: TimeInterval($0.startTimeSeconds), end: TimeInterval($0.endTimeSeconds))
        }, minimumDuration: 0.05)
    }

    public func release() async {
        manager = nil
    }

    /// One voice embedding (WeSpeaker, 256 numbers, not normalized) per time span of `samples`,
    /// without segmentation or clustering: for comparing stretches of speech with a known voice
    /// (`VoicePrint`). Spans in seconds; one that is empty or outside the audio gets an empty vector.
    public func embeddings(_ samples: [Float], spans: [(start: TimeInterval, end: TimeInterval)]) async throws -> [[Float]] {
        try await prepare()
        guard let manager else { return [] }
        let length = Double(samples.count) / SpeakerDiarizationAudio.sampleRate
        let usable = spans.enumerated().filter { $0.element.start >= 0 && $0.element.end - $0.element.start >= 0.05 && $0.element.start < length }
        let vectors = try await manager.embed(samples, spans: usable.map { $0.element.start ..< min($0.element.end, length) })
        var result = [[Float]](repeating: [], count: spans.count)
        for (entry, vector) in zip(usable, vectors) { result[entry.offset] = vector }
        return result
    }

    /// `OfflineDiarizerManager` is not declared Sendable. After `initialize` it only reads its
    /// models and configuration (FluidAudio documents the same for its own use), and this actor
    /// runs one request at a time through it.
    private struct ManagerBox: @unchecked Sendable {
        let manager: OfflineDiarizerManager

        func process(_ samples: [Float]) async throws -> DiarizationResult {
            try await manager.process(audio: samples)
        }

        func embed(_ samples: [Float], spans: [Range<TimeInterval>]) async throws -> [[Float]] {
            guard !spans.isEmpty else { return [] }
            return try await manager.embedSpans(audioSource: ArrayAudioSampleSource(samples: samples), spans: spans)
        }
    }

    /// The `psi` vector of the PLDA model: a base64 float32 tensor in the parameters file (the
    /// format FluidAudio's own loader reads).
    static func pldaPsi(from url: URL) throws -> [Double] {
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        guard let root = object as? [String: Any], let tensors = root["tensors"] as? [String: Any],
              let psi = tensors["psi"] as? [String: Any], let encoded = psi["data_base64"] as? String,
              let data = Data(base64Encoded: encoded, options: [.ignoreUnknownCharacters]),
              data.count >= MemoryLayout<Float>.size, data.count % MemoryLayout<Float>.size == 0
        else { throw Failure.invalidParameters }
        var floats = [Float](repeating: 0, count: data.count / MemoryLayout<Float>.size)
        _ = floats.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        return floats.map(Double.init)
    }
}
