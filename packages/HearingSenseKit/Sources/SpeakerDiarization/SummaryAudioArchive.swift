import AVFAudio
import Foundation

/// What is kept of the audio a summary was written from: one part per piece of audio (the
/// excerpt of the first summary, then one part for each update while the conversation was
/// followed), with who spoke when in it.
public struct SummaryAudioManifest: Hashable, Sendable, Codable {
    public struct Part: Hashable, Sendable, Codable {
        public var file: String
        /// Wall-clock time of the first sample.
        public var start: Date
        public var duration: TimeInterval
        public var sampleRate: Double
        /// Seconds from the start of this part. Empty when the audio could not be diarized.
        public var turns: [SpeakerTurn]

        public var end: Date { start.addingTimeInterval(duration) }
    }

    public var parts: [Part] = []

    public init(parts: [Part] = []) {
        self.parts = parts
    }

    public var duration: TimeInterval { parts.reduce(0) { $0 + $1.duration } }
    public var speakerCount: Int { Set(parts.flatMap { $0.turns.map(\.speaker) }).count }
}

/// The audio of the speech that summaries were written from, on the device only.
///
/// This is the one place where Hearing Sense writes audio to storage, and only this: the stretch
/// of buffered audio that a summary the user asked for covers, when that summary is saved. All
/// other audio stays in memory and expires (`ConversationAudioBuffer`). A summary's audio is
/// deleted with the summary.
///
/// Layout: `<directory>/<record id>/manifest.json` and `part-000.m4a`, `part-001.m4a`, … (AAC,
/// mono). The directory is excluded from backups; on iOS the files are protected until the first
/// unlock after a restart, like the summary history.
public struct SummaryAudioArchive: Sendable {
    public enum Failure: Error, Equatable {
        case emptyClip
        case encodingFailed
    }

    public let directory: URL
    /// AAC bit rate for one channel of speech.
    public var bitRate = 48000

    public init(directory: URL) {
        self.directory = directory
    }

    /// `Application Support/SummaryAudio`.
    public static func defaultDirectory() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("SummaryAudio", isDirectory: true)
    }

    private func folder(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString, isDirectory: true) }
    private func manifestURL(_ id: UUID) -> URL { folder(id).appendingPathComponent("manifest.json") }

    public func manifest(for id: UUID) -> SummaryAudioManifest? {
        guard let data = try? Data(contentsOf: manifestURL(id)) else { return nil }
        return try? JSONDecoder().decode(SummaryAudioManifest.self, from: data)
    }

    /// The audio files of a summary, in order.
    public func files(for id: UUID) -> [URL] {
        (manifest(for: id)?.parts ?? []).map { folder(id).appendingPathComponent($0.file) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    public func hasAudio(for id: UUID) -> Bool { !files(for: id).isEmpty }

    /// Saves `clip` as the next part of the summary's audio.
    /// - Parameter turns: who spoke when, in seconds since the reference date (as
    ///   `SpeakerLabels.turns`); the turns inside the clip are kept with it.
    @discardableResult
    public func append(_ clip: ConversationAudioBuffer.Clip, turns: [SpeakerTurn], to id: UUID) throws -> SummaryAudioManifest.Part {
        guard !clip.samples.isEmpty, clip.sampleRate > 0 else { throw Failure.emptyClip }
        let manager = FileManager.default
        try prepareDirectory()
        try manager.createDirectory(at: folder(id), withIntermediateDirectories: true)
        var manifest = manifest(for: id) ?? SummaryAudioManifest()
        let name = String(format: "part-%03d.m4a", manifest.parts.count)
        let url = folder(id).appendingPathComponent(name)
        try? manager.removeItem(at: url)
        do {
            try Self.encode(clip, to: url, bitRate: bitRate)
        } catch {
            try? manager.removeItem(at: url)
            if manifest.parts.isEmpty { try? manager.removeItem(at: folder(id)) }
            throw error
        }
        let offset = clip.start.timeIntervalSinceReferenceDate
        let inside = turns.compactMap { turn -> SpeakerTurn? in
            let start = max(turn.start - offset, 0), end = min(turn.end - offset, clip.duration)
            return end > start ? SpeakerTurn(speaker: turn.speaker, start: start, end: end) : nil
        }
        let part = SummaryAudioManifest.Part(file: name, start: clip.start, duration: clip.duration, sampleRate: clip.sampleRate,
                                             turns: inside)
        manifest.parts.append(part)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(manifest).write(to: manifestURL(id), options: .atomic)
        protect(url)
        protect(manifestURL(id))
        return part
    }

    public func delete(_ id: UUID) throws {
        let url = folder(id)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }

    public func deleteAll() throws {
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
    }

    /// Deletes audio whose summary no longer exists (a summary deleted while its audio could not
    /// be, or a save that was interrupted). Returns how many were removed.
    @discardableResult
    public func removeOrphans(keeping ids: Set<UUID>) -> Int {
        let manager = FileManager.default
        guard let entries = try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return 0 }
        var removed = 0
        for entry in entries where UUID(uuidString: entry.lastPathComponent).map({ !ids.contains($0) }) ?? true {
            if (try? manager.removeItem(at: entry)) != nil { removed += 1 }
        }
        return removed
    }

    /// Bytes on disk of everything kept.
    public var totalBytes: Int {
        guard let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        return files.compactMap { ($0 as? URL).flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize } }.reduce(0, +)
    }

    private func prepareDirectory() throws {
        let manager = FileManager.default
        guard !manager.fileExists(atPath: directory.path) else { return }
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var url = directory
        try? url.setResourceValues(values)
        protect(directory)
    }

    private func protect(_ url: URL) {
        #if os(iOS)
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                               ofItemAtPath: url.path)
        #endif
    }

    private static func encode(_ clip: ConversationAudioBuffer.Clip, to url: URL, bitRate: Int) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: clip.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: bitRate,
        ]
        guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: clip.sampleRate, channels: 1, interleaved: false)
        else { throw Failure.encodingFailed }
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatInt16, interleaved: false)
        // Written in pieces so that no second copy of the whole clip is allocated.
        let chunk = 1 << 15
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(chunk)) else {
            throw Failure.encodingFailed
        }
        var position = 0
        try clip.samples.withUnsafeBufferPointer { samples in
            while position < samples.count {
                let count = min(chunk, samples.count - position)
                buffer.frameLength = AVAudioFrameCount(count)
                buffer.int16ChannelData![0].update(from: samples.baseAddress! + position, count: count)
                try file.write(from: buffer)
                position += count
            }
        }
        file.close()
    }
}
