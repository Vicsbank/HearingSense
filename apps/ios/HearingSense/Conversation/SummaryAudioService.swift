import ConversationUnderstanding
import Foundation
import SpeakerDiarization
import SpeakerDiarizationRuntime

/// The audio side of a requested summary: who spoke when, and the stored recording.
///
/// While "Transcribe nearby speech" is on, the last minutes of microphone audio are held in memory
/// only (`ConversationAudioBuffer`) and expire there; nothing analyses them. When the user asks
/// for a summary, the stretch the summary is written from is diarized on this iPhone (FluidAudio,
/// Core ML models from the app bundle, no network) and, once the summary is saved, written to
/// Application Support beside it. Audio that no summary was made from is never written anywhere.
@MainActor
final class SummaryAudioService {
    /// One analysed stretch that waits for its summary to be saved.
    struct Analysis: Sendable {
        var clip: ConversationAudioBuffer.Clip
        /// nil: the voices could not be analysed (the summary then names no speakers).
        var labels: SpeakerLabels?
    }

    /// Memory only. A little longer than the transcript buffer keeps its utterances.
    static let bufferSeconds: TimeInterval = 150
    /// Audio kept before the first and after the last utterance of a stretch.
    static let margin: TimeInterval = 0.5
    static let modelsBundleName = "SpeakerDiarizationModels"

    let buffer = ConversationAudioBuffer(capacitySeconds: SummaryAudioService.bufferSeconds)
    let tap: ConversationAudioTap
    private let diarizer: (any SpeakerDiarizing)?
    /// Which diarizer is in use (for the diagnostics report).
    private(set) var engineLabel = "none"
    private let archive: SummaryAudioArchive?
    /// Turns of this conversation's earlier analyses, so that "Speaker 1" stays the same voice.
    private var earlierTurns: [SpeakerTurn] = []
    private var writeTask: Task<Void, Never>?
    private var log: (String) -> Void = { _ in }
    private(set) var lastSummary: String?
    private(set) var analysesMade = 0
    private(set) var analysesFailed = 0
    private(set) var partsStored = 0

    static var bundledModelsDirectory: URL? {
        guard let url = Bundle.main.url(forResource: modelsBundleName, withExtension: "bundle"),
              FluidAudioDiarizer.hasModels(in: url) else { return nil }
        return url
    }

    /// The Sortformer model, where the app has one: in the models bundle, or (Debug builds, for
    /// measurements) in `Documents/diarization-models`. Without it the pyannote pipeline is used.
    static var sortformerModel: URL? {
        let name = "SortformerNvidiaHigh_v2.1.mlmodelc"
        var candidates = [Bundle.main.url(forResource: modelsBundleName, withExtension: "bundle")?.appendingPathComponent(name)]
        #if DEBUG
        candidates.append(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("diarization-models/" + name))
        #endif
        return candidates.compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("coremldata.bin").path)
            || FileManager.default.fileExists(atPath: $0.appendingPathComponent("model0").path) }
    }

    /// - Parameters:
    ///   - storesAudio: false for UI checks and previews (nothing is read or written).
    ///   - allowsAnalysis: false while model inference is prohibited (device test mode).
    init(storesAudio: Bool, allowsAnalysis: Bool = true) {
        tap = ConversationAudioTap(buffer: buffer)
        if !allowsAnalysis {
            diarizer = nil
        } else if let sortformer = Self.sortformerModel, let models = Self.bundledModelsDirectory {
            // Sortformer decides who is who; the pyannote pipeline fills in speech it missed.
            diarizer = FusedSpeakerDiarizer(primary: SortformerSpeakerDiarizer(modelURL: sortformer, mode: .highContext),
                                            secondary: FluidAudioDiarizer(modelsDirectory: models))
            engineLabel = "Sortformer high context + pyannote community-1"
        } else if let models = Self.bundledModelsDirectory {
            diarizer = FluidAudioDiarizer(modelsDirectory: models)
            engineLabel = "pyannote community-1"
        } else {
            diarizer = nil
        }
        archive = storesAudio ? (try? SummaryAudioArchive.defaultDirectory()).map { SummaryAudioArchive(directory: $0) } : nil
    }

    func setLogger(_ logger: @escaping (String) -> Void) { log = logger }

    var canAnalyse: Bool { diarizer != nil }

    // MARK: - Memory buffer

    func setBuffering(_ isOn: Bool) {
        buffer.setEnabled(isOn)
        if isOn { warmUpOnce() }
        if !isOn { forgetConversation() }
    }

    /// The temporary audio and what was learned about the voices are dropped (stored summaries'
    /// recordings stay).
    func clearTemporaryAudio() {
        buffer.clear()
        forgetConversation()
    }

    func forgetConversation() { earlierTurns = [] }

    /// The first load of the models after the app was opened takes long (Sortformer: 12–13 s on
    /// an iPhone 17), a later one in the same launch a fraction of a second. So they are loaded
    /// once in the background when listening starts and released again at once; a summary asked
    /// for before that is done waits for it (`isWarmingUp`, for the hint on screen).
    private var warmUp: Task<Void, Never>?
    private(set) var isWarmingUp = false

    private func warmUpOnce() {
        guard warmUp == nil, let diarizer else { return }
        isWarmingUp = true
        warmUp = Task { [weak self] in
            await Task.detached(priority: .utility) {
                try? await diarizer.prepare()
                await diarizer.release()
            }.value
            self?.isWarmingUp = false
        }
    }

    func releaseModels() {
        guard let diarizer else { return }
        Task { await diarizer.release() }
    }

    // MARK: - Analysis

    /// The audio of `utterances` and who said each of them. nil: none of that audio is in memory.
    func analyse(_ utterances: [BufferedUtterance], continuing: Bool) async -> Analysis? {
        guard let first = utterances.first, let last = utterances.last,
              let clip = buffer.clip(from: first.start.addingTimeInterval(-Self.margin), to: last.end.addingTimeInterval(Self.margin))
        else { return nil }
        guard let diarizer else { return Analysis(clip: clip, labels: nil) }
        let earlier = continuing ? earlierTurns : []
        await warmUp?.value
        // The models are held only for the analysis (some 300–550 MB); a reload takes 0.2 s.
        defer { releaseModels() }
        do {
            let labels = try await Task.detached(priority: .userInitiated) {
                try await diarizer.prepare()
                return try await SpeakerLabeler.label(utterances: utterances.map { (start: $0.start, end: $0.end) },
                                                      words: utterances.map(\.wordSpans), clip: clip,
                                                      diarizer: diarizer, earlier: earlier)
            }.value
            analysesMade += 1
            earlierTurns = (earlier + labels.turns).suffix(2000)
            lastSummary = labels.diagnosticSummary
            log("Speaker analysis: \(labels.diagnosticSummary)")
            return Analysis(clip: clip, labels: labels)
        } catch is CancellationError {
            return nil
        } catch {
            analysesFailed += 1
            log("Speaker analysis failed (\(type(of: error))); the summary names no speakers")
            return Analysis(clip: clip, labels: nil)
        }
    }

    // MARK: - Stored recordings

    /// Writes the analysed stretch beside the saved summary `id` (in the background, in order).
    func store(_ analysis: Analysis, for id: UUID) {
        guard let archive else { return }
        let previous = writeTask
        writeTask = Task.detached(priority: .utility) { [weak self] in
            await previous?.value
            let stored = (try? archive.append(analysis.clip, turns: analysis.labels?.turns ?? [], to: id)) != nil
            await self?.didStore(stored, seconds: analysis.clip.duration)
        }
    }

    private func didStore(_ stored: Bool, seconds: TimeInterval) {
        if stored { partsStored += 1 }
        log(stored ? "Summary audio stored: \(String(format: "%.1f", seconds)) s" : "Summary audio could not be stored")
    }

    /// Waits until every pending write has finished (tests and the self-test).
    func flush() async { await writeTask?.value }

    func manifest(for id: UUID) -> SummaryAudioManifest? { archive?.manifest(for: id) }
    func files(for id: UUID) -> [URL] { archive?.files(for: id) ?? [] }

    func delete(_ ids: Set<UUID>) {
        guard let archive else { return }
        let previous = writeTask
        writeTask = Task.detached(priority: .utility) {
            await previous?.value
            for id in ids { try? archive.delete(id) }
        }
    }

    func deleteAll() {
        guard let archive else { return }
        let previous = writeTask
        writeTask = Task.detached(priority: .utility) {
            await previous?.value
            try? archive.deleteAll()
        }
    }

    /// Recordings whose summary no longer exists are removed. Call only with the complete list of
    /// saved summaries.
    func removeOrphans(keeping ids: Set<UUID>) {
        guard let archive else { return }
        let removed = archive.removeOrphans(keeping: ids)
        if removed > 0 { log("Summary audio: \(removed) recording(s) without a summary removed") }
    }

    var reportText: String {
        let status = buffer.status
        return "Speaker analysis: \(canAnalyse ? engineLabel : "not available"), \(analysesMade) made, \(analysesFailed) failed"
            + "; audio buffer \(status.isEnabled ? "on" : "off"), \(String(format: "%.0f", status.bufferedSeconds)) s in memory"
            + "; recordings stored this launch \(partsStored), on disk \((archive?.totalBytes ?? 0) / 1024) KB"
            + (lastSummary.map { "; last: \($0)" } ?? "")
    }
}

extension SpeakerLabels {
    /// `pieces` in the form the excerpt takes.
    var excerptPieces: [[(words: Range<Int>, speaker: Int)]] { pieces.map { $0.map { (words: $0.words, speaker: $0.speaker) } } }
}
