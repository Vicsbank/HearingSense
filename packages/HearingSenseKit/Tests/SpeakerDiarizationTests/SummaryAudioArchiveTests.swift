import AVFAudio
import Foundation
import Testing
@testable import SpeakerDiarization

@Suite struct SummaryAudioArchiveTests {
    private let origin = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func makeArchive() -> SummaryAudioArchive {
        SummaryAudioArchive(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("hs-summary-audio-tests-\(UUID().uuidString)", isDirectory: true))
    }

    /// A synthetic tone, never recorded audio.
    private func clip(seconds: TimeInterval, rate: Double = 48000, startOffset: TimeInterval = 0) -> ConversationAudioBuffer.Clip {
        let samples = (0 ..< Int(seconds * rate)).map { Int16(9000 * sin(2 * Double.pi * 330 * Double($0) / rate)) }
        return ConversationAudioBuffer.Clip(samples: samples, sampleRate: rate, start: origin.addingTimeInterval(startOffset))
    }

    private func absolute(_ speaker: Int, _ start: TimeInterval, _ end: TimeInterval) -> SpeakerTurn {
        let base = origin.timeIntervalSinceReferenceDate
        return SpeakerTurn(speaker: speaker, start: base + start, end: base + end)
    }

    @Test func aSummarysAudioIsWrittenAndCanBeReadBack() throws {
        let archive = makeArchive()
        defer { try? archive.deleteAll() }
        let id = UUID()
        #expect(!archive.hasAudio(for: id))
        let part = try archive.append(clip(seconds: 4), turns: [absolute(1, 0.5, 2), absolute(2, 2, 6), absolute(1, -3, -1)], to: id)
        #expect(part.file == "part-000.m4a")
        #expect(part.duration == 4)
        // Turns are stored relative to the part and cut to it; a turn outside it is dropped.
        #expect(part.turns == [SpeakerTurn(speaker: 1, start: 0.5, end: 2), SpeakerTurn(speaker: 2, start: 2, end: 4)])
        let files = archive.files(for: id)
        #expect(files.count == 1)
        let file = try AVAudioFile(forReading: files[0])
        #expect(file.fileFormat.channelCount == 1)
        #expect(file.fileFormat.sampleRate == 48000)
        #expect(abs(Double(file.length) / 48000 - 4) < 0.15)
        // Compressed: far smaller than the 384 000 bytes of the PCM.
        let size = try #require(try files[0].resourceValues(forKeys: [.fileSizeKey]).fileSize)
        #expect(size > 2000 && size < 80000)
        #expect(archive.totalBytes >= size)
        #expect(try archive.directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }

    @Test func anUpdateAddsAPart() throws {
        let archive = makeArchive()
        defer { try? archive.deleteAll() }
        let id = UUID()
        try archive.append(clip(seconds: 3), turns: [absolute(1, 0, 3)], to: id)
        try archive.append(clip(seconds: 2, rate: 16000, startOffset: 3), turns: [absolute(2, 3.5, 4.5)], to: id)
        let manifest = try #require(archive.manifest(for: id))
        #expect(manifest.parts.map(\.file) == ["part-000.m4a", "part-001.m4a"])
        #expect(manifest.duration == 5)
        #expect(manifest.speakerCount == 2)
        #expect(manifest.parts[1].turns == [SpeakerTurn(speaker: 2, start: 0.5, end: 1.5)])
        #expect(manifest.parts[1].start == origin.addingTimeInterval(3))
        #expect(archive.files(for: id).count == 2)
    }

    @Test func deletingASummaryDeletesItsAudio() throws {
        let archive = makeArchive()
        defer { try? archive.deleteAll() }
        let kept = UUID(), deleted = UUID()
        try archive.append(clip(seconds: 2), turns: [], to: kept)
        try archive.append(clip(seconds: 2), turns: [], to: deleted)
        try archive.delete(deleted)
        #expect(!archive.hasAudio(for: deleted))
        #expect(archive.manifest(for: deleted) == nil)
        #expect(archive.hasAudio(for: kept))
        try archive.delete(deleted) // deleting what is not there is not an error
        try archive.deleteAll()
        #expect(!archive.hasAudio(for: kept))
        #expect(archive.totalBytes == 0)
    }

    @Test func audioWithoutASummaryIsRemoved() throws {
        let archive = makeArchive()
        defer { try? archive.deleteAll() }
        let kept = UUID(), orphan = UUID()
        try archive.append(clip(seconds: 2), turns: [], to: kept)
        try archive.append(clip(seconds: 2), turns: [], to: orphan)
        try Data("x".utf8).write(to: archive.directory.appendingPathComponent("stray.tmp"))
        #expect(archive.removeOrphans(keeping: [kept]) == 2)
        #expect(archive.hasAudio(for: kept))
        #expect(!archive.hasAudio(for: orphan))
        #expect(archive.removeOrphans(keeping: [kept]) == 0)
    }

    @Test func anEmptyClipIsNotSaved() {
        let archive = makeArchive()
        let id = UUID()
        #expect(throws: SummaryAudioArchive.Failure.emptyClip) {
            try archive.append(ConversationAudioBuffer.Clip(samples: [], sampleRate: 48000, start: origin), turns: [], to: id)
        }
        #expect(!FileManager.default.fileExists(atPath: archive.directory.appendingPathComponent(id.uuidString).path))
    }
}
