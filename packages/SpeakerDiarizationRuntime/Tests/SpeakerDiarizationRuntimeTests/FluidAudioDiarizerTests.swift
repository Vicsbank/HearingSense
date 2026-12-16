import Foundation
import SpeakerDiarization
@testable import SpeakerDiarizationRuntime
import Testing

/// The adapter around FluidAudio. The model run needs the models and the synthetic test
/// recordings, which are not in Git: it is skipped without them (tools/prepare_diarization_models.py,
/// tools/diarization_test/make_synthetic_dialog.py).
@Suite struct FluidAudioDiarizerTests {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static let models = root.appendingPathComponent("apps/ios/HearingSense/Resources/SpeakerDiarizationModels.bundle")
    private static let recording = root.appendingPathComponent("data/test_signals/diarization_v1/turns.wav")

    private func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hs-diarizer-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func aFolderWithoutModelsIsReportedAndNothingIsDownloaded() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(!FluidAudioDiarizer.hasModels(in: folder))
        let diarizer = FluidAudioDiarizer(modelsDirectory: folder)
        await #expect(throws: FluidAudioDiarizer.Failure.modelsMissing("Segmentation.mlmodelc")) { try await diarizer.prepare() }
        #expect(await !diarizer.isLoaded)
        // Nothing was fetched into the folder.
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @Test func thePldaVectorIsReadFromTheParametersFile() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let values: [Float] = [0.5, 2, -1.25]
        let encoded = values.withUnsafeBufferPointer { Data(buffer: $0) }.base64EncodedString()
        let file = folder.appendingPathComponent("plda-parameters.json")
        try JSONSerialization.data(withJSONObject: ["tensors": ["psi": ["data_base64": encoded]]]).write(to: file)
        #expect(try FluidAudioDiarizer.pldaPsi(from: file) == [0.5, 2, -1.25])
    }

    @Test func aDamagedParametersFileIsRefused() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("plda-parameters.json")
        for object in [["tensors": [:]], ["tensors": ["psi": ["data_base64": "AAA="]]], ["tensors": ["psi": ["data_base64": ""]]]] as [[String: Any]] {
            try JSONSerialization.data(withJSONObject: object).write(to: file)
            #expect(throws: FluidAudioDiarizer.Failure.invalidParameters) { try FluidAudioDiarizer.pldaPsi(from: file) }
        }
    }

    @Test func shortInterjectionsAreKeptByDefault() {
        #expect(FluidAudioDiarizer.Configuration().minimumSegmentSeconds == 0)
        #expect(FluidAudioDiarizer.Configuration().maximumSpeakers == nil)
    }

    @Test(.enabled(if: FluidAudioDiarizer.hasModels(in: models) && FileManager.default.fileExists(atPath: recording.path)))
    func aSyntheticDialogueGivesTurnsOfMoreThanOneSpeaker() async throws {
        let data = try Data(contentsOf: Self.recording)
        // 16 kHz mono 16-bit PCM with the canonical 44-byte header (make_synthetic_dialog.py).
        let samples: [Float] = data.dropFirst(44).withUnsafeBytes { raw in
            raw.bindMemory(to: Int16.self).prefix(16000 * 60).map { Float($0) / 32768 }
        }
        let diarizer = FluidAudioDiarizer(modelsDirectory: Self.models)
        let turns = try await diarizer.diarize(samples)
        #expect(await diarizer.isLoaded)
        #expect(SpeakerTurns.speakers(in: turns).count >= 2)
        #expect(turns.allSatisfy { $0.start >= 0 && $0.end <= 60.5 && $0.end > $0.start })
        // Speakers are numbered from 1 (0 would read as "unknown" in the attribution).
        #expect(turns.allSatisfy { $0.speaker >= 1 })
        await diarizer.release()
        #expect(await !diarizer.isLoaded)
    }
}
