import CryptoKit
import Foundation

/// The files of a checkpoint on disk while it is downloaded and after it is installed.
///
/// ```
/// <root>/                         Application Support/Models/<directoryName>
///   .chunks-<revision>/           downloaded pieces: <file>.part<N>
///   .incoming-<revision>/         assembled files whose SHA-256 matched
///   <revision>/                   the installed checkpoint (moved here in one step)
/// ```
///
/// Only these three folders are touched. Synchronous: call it off the main thread.
public struct ModelStore: Sendable {
    public enum Failure: Error, Hashable, Sendable {
        /// A piece or an assembled file does not have the size or checksum of the manifest.
        case corrupt(file: String)
        case disk
    }

    public let source: ModelSource
    public let root: URL

    public init(source: ModelSource, root: URL) {
        self.source = source
        self.root = root
    }

    /// `Application Support/Models/<directoryName>` of this app.
    public static func defaultRoot(for source: ModelSource) -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Models", isDirectory: true)
            .appendingPathComponent(source.directoryName, isDirectory: true)
    }

    private var revision: String { source.manifest.revision }
    var chunksDirectory: URL { root.appendingPathComponent(".chunks-" + revision, isDirectory: true) }
    var incomingDirectory: URL { root.appendingPathComponent(".incoming-" + revision, isDirectory: true) }
    public var installedDirectory: URL { root.appendingPathComponent(revision, isDirectory: true) }

    private func size(of url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), values.isRegularFile == true
        else { return nil }
        return values.fileSize.map(Int64.init)
    }

    // MARK: State

    /// Every file of the manifest is in the installed folder with its size. Checksums were
    /// verified before the folder was moved there and are not computed again here.
    public var isInstalled: Bool {
        let directory = installedDirectory
        guard FileManager.default.fileExists(atPath: directory.appendingPathComponent(ModelManifest.fileName).path) else { return false }
        return source.manifest.files.allSatisfy { size(of: directory.appendingPathComponent($0.name)) == $0.bytes }
    }

    func isAssembled(_ file: ModelManifest.File) -> Bool {
        size(of: incomingDirectory.appendingPathComponent(file.name)) == file.bytes
    }

    func hasPart(_ chunk: ModelSource.Chunk) -> Bool {
        size(of: chunksDirectory.appendingPathComponent(chunk.partName)) == chunk.bytes
    }

    /// How far the file's assembly got: the number of leading pieces already appended.
    private func assembledChunkCount(of file: ModelManifest.File) -> Int {
        guard let size = size(of: assemblingURL(file)) else { return 0 }
        return source.chunks(of: file).prefix { $0.range.upperBound <= size }.count
    }

    private func assemblingURL(_ file: ModelManifest.File) -> URL {
        incomingDirectory.appendingPathComponent(file.name + ".assembling")
    }

    /// Pieces that still have to be downloaded.
    public func missingChunks() -> [ModelSource.Chunk] {
        guard !isInstalled else { return [] }
        return source.manifest.files.flatMap { file -> [ModelSource.Chunk] in
            if isAssembled(file) { return [] }
            let appended = assembledChunkCount(of: file)
            return source.chunks(of: file).filter { $0.index >= appended && !hasPart($0) }
        }
    }

    /// Bytes that are on disk and will not be downloaded again.
    public var completedBytes: Int64 {
        if isInstalled { return source.manifest.totalBytes }
        let missing = missingChunks().reduce(Int64(0)) { $0 + $1.bytes }
        return source.manifest.totalBytes - missing
    }

    /// Bytes this store holds on disk in any of its three folders.
    public var bytesOnDisk: Int64 {
        var total: Int64 = 0
        for directory in [chunksDirectory, incomingDirectory, installedDirectory] {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            for name in names { total += size(of: directory.appendingPathComponent(name)) ?? 0 }
        }
        return total
    }

    // MARK: Download

    /// Takes a downloaded piece (the temporary file of a download task). Its size must be the
    /// piece's size.
    public func store(_ chunk: ModelSource.Chunk, from temporary: URL) throws {
        guard size(of: temporary) == chunk.bytes else {
            try? FileManager.default.removeItem(at: temporary)
            throw Failure.corrupt(file: chunk.file)
        }
        do {
            try FileManager.default.createDirectory(at: chunksDirectory, withIntermediateDirectories: true)
            excludeFromBackup(root)
            let destination = chunksDirectory.appendingPathComponent(chunk.partName)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: temporary, to: destination)
        } catch {
            throw Failure.disk
        }
    }

    /// Joins the pieces of every file that is complete and checks its SHA-256. A file whose
    /// checksum is wrong is deleted with all its pieces and reported.
    ///
    /// Pieces are deleted as they are appended, so the checkpoint never needs twice its size. An
    /// assembly that was cut off (the app was terminated) continues where it stopped.
    public func assembleCompleteFiles(isCancelled: () -> Bool = { false }) throws {
        for file in source.manifest.files where !isAssembled(file) {
            let chunks = source.chunks(of: file)
            let appended = assembledChunkCount(of: file)
            guard chunks.dropFirst(appended).allSatisfy(hasPart) else { continue }
            try assemble(file, chunks: chunks, alreadyAppended: appended, isCancelled: isCancelled)
        }
    }

    private func assemble(_ file: ModelManifest.File, chunks: [ModelSource.Chunk], alreadyAppended: Int,
                          isCancelled: () -> Bool) throws
    {
        let manager = FileManager.default
        let assembling = assemblingURL(file)
        var digest = SHA256()
        do {
            try manager.createDirectory(at: incomingDirectory, withIntermediateDirectories: true)
            let keep = alreadyAppended > 0 ? chunks[alreadyAppended - 1].range.upperBound : 0
            if !manager.fileExists(atPath: assembling.path) { manager.createFile(atPath: assembling.path, contents: nil) }
            let output = try FileHandle(forUpdating: assembling)
            defer { try? output.close() }
            // Anything after the last whole piece is from a cut-off append.
            try output.truncate(atOffset: UInt64(keep))
            try output.seek(toOffset: 0)
            var remaining = keep
            while remaining > 0 {
                guard let data = try output.read(upToCount: Int(min(remaining, 4 * 1024 * 1024))), !data.isEmpty else { throw Failure.disk }
                digest.update(data: data)
                remaining -= Int64(data.count)
            }
            try output.seekToEnd()
            for chunk in chunks.dropFirst(alreadyAppended) {
                if isCancelled() { throw CancellationError() }
                let part = chunksDirectory.appendingPathComponent(chunk.partName)
                let input = try FileHandle(forReadingFrom: part)
                defer { try? input.close() }
                while let data = try input.read(upToCount: 4 * 1024 * 1024), !data.isEmpty {
                    digest.update(data: data)
                    try output.write(contentsOf: data)
                }
                try output.synchronize()
                try manager.removeItem(at: part)
            }
        } catch let error as CancellationError {
            throw error
        } catch let error as Failure {
            throw error
        } catch {
            throw Failure.disk
        }
        let checksum = digest.finalize().map { String(format: "%02x", $0) }.joined()
        guard checksum == file.sha256.lowercased(), size(of: assembling) == file.bytes else {
            discard(file)
            throw Failure.corrupt(file: file.name)
        }
        do {
            try manager.moveItem(at: assembling, to: incomingDirectory.appendingPathComponent(file.name))
        } catch {
            throw Failure.disk
        }
    }

    /// Removes everything downloaded of one file, so that it is fetched again.
    func discard(_ file: ModelManifest.File) {
        let manager = FileManager.default
        try? manager.removeItem(at: assemblingURL(file))
        try? manager.removeItem(at: incomingDirectory.appendingPathComponent(file.name))
        for chunk in source.chunks(of: file) {
            try? manager.removeItem(at: chunksDirectory.appendingPathComponent(chunk.partName))
        }
    }

    /// Moves the verified files into place as the installed checkpoint. Returns false while
    /// files are still missing.
    @discardableResult
    public func installIfComplete() throws -> Bool {
        if isInstalled { return true }
        guard source.manifest.files.allSatisfy(isAssembled) else { return false }
        let manager = FileManager.default
        do {
            // Exactly the manifest's files: the model loader scans the folder.
            let expected = Set(source.manifest.files.map(\.name))
            for name in try manager.contentsOfDirectory(atPath: incomingDirectory.path) where !expected.contains(name) {
                try manager.removeItem(at: incomingDirectory.appendingPathComponent(name))
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(source.manifest).write(to: incomingDirectory.appendingPathComponent(ModelManifest.fileName), options: .atomic)
            try? manager.removeItem(at: installedDirectory)
            try manager.moveItem(at: incomingDirectory, to: installedDirectory)
            try? manager.removeItem(at: chunksDirectory)
            excludeFromBackup(root)
            return true
        } catch {
            throw Failure.disk
        }
    }

    /// Deletes the checkpoint and every partial download of it.
    public func removeEverything() {
        for directory in [chunksDirectory, incomingDirectory, installedDirectory] {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    /// A model can be downloaded again: it does not belong in a backup.
    private func excludeFromBackup(_ url: URL) {
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }
}
