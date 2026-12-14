import Foundation

/// What a downloaded language-model checkpoint consists of: every file with its size and SHA-256.
/// The JSON form is the `hearing-sense-model-manifest.json` that `CachedModelInstaller`
/// (QwenRuntime) reads, so a downloaded checkpoint and a cable-installed one look the same on disk.
public struct ModelManifest: Hashable, Sendable, Codable {
    public struct File: Hashable, Sendable, Codable {
        public var name: String
        public var bytes: Int64
        public var sha256: String

        public init(name: String, bytes: Int64, sha256: String) {
            self.name = name
            self.bytes = bytes
            self.sha256 = sha256
        }
    }

    public var version: Int
    public var modelID: String
    public var revision: String
    public var license: String
    public var files: [File]

    public init(version: Int = 1, modelID: String, revision: String, license: String, files: [File]) {
        self.version = version
        self.modelID = modelID
        self.revision = revision
        self.license = license
        self.files = files
    }

    public static let fileName = "hearing-sense-model-manifest.json"

    public var totalBytes: Int64 { files.reduce(0) { $0 + $1.bytes } }

    /// A manifest the downloader accepts: plain file names (no path components), positive sizes,
    /// well-formed checksums, no duplicates.
    public var isWellFormed: Bool {
        guard version == 1, !files.isEmpty, Set(files.map(\.name)).count == files.count else { return false }
        return files.allSatisfy { file in
            !file.name.isEmpty && file.name != "." && file.name != ".." && !file.name.hasPrefix(".")
                && !file.name.contains("/") && !file.name.contains("\\") && file.name != Self.fileName
                && file.bytes > 0 && file.sha256.count == 64 && file.sha256.allSatisfy(\.isHexDigit)
        }
    }
}

/// Where a checkpoint is downloaded from and how.
public struct ModelSource: Hashable, Sendable {
    public var manifest: ModelManifest
    /// Each file is at `baseURL/<name>`. The server must answer byte-range requests.
    public var baseURL: URL
    /// Files larger than this are fetched in pieces of this size, so that an interrupted download
    /// loses at most the pieces that were on the way.
    public var chunkBytes: Int64
    /// Folder below `Application Support/Models/`.
    public var directoryName: String

    public init(manifest: ModelManifest, baseURL: URL, chunkBytes: Int64, directoryName: String) {
        self.manifest = manifest
        self.baseURL = baseURL
        self.chunkBytes = chunkBytes
        self.directoryName = directoryName
    }

    /// One piece of one file.
    public struct Chunk: Hashable, Sendable {
        public var file: String
        public var index: Int
        /// Byte offsets in the file.
        public var range: Range<Int64>
        /// The file has this piece only: it is requested without a range.
        public var isWholeFile: Bool

        public var bytes: Int64 { range.upperBound - range.lowerBound }
        var partName: String { "\(file).part\(index)" }
        /// Carried by the download task, so that a task found after a relaunch is recognized.
        var taskDescription: String { "\(index)|\(file)" }

        static func parse(taskDescription: String?, in source: ModelSource) -> Chunk? {
            guard let parts = taskDescription?.split(separator: "|", maxSplits: 1), parts.count == 2,
                  let index = Int(parts[0]), let file = source.manifest.files.first(where: { $0.name == parts[1] })
            else { return nil }
            let chunks = source.chunks(of: file)
            return chunks.indices.contains(index) ? chunks[index] : nil
        }
    }

    public func chunks(of file: ModelManifest.File) -> [Chunk] {
        let size = max(chunkBytes, 1)
        let count = Int((file.bytes + size - 1) / size)
        return (0 ..< count).map { index in
            let start = Int64(index) * size
            return Chunk(file: file.name, index: index, range: start ..< min(start + size, file.bytes), isWholeFile: count == 1)
        }
    }

    public var allChunks: [Chunk] { manifest.files.flatMap(chunks(of:)) }
}

extension ModelSource {
    /// Qwen3.5-4B, MLX 4-bit: the checkpoint that was benchmarked and validated on the iPhone
    /// (Window 9), pinned to its Hugging Face commit. Sizes and checksums were computed on
    /// 2026-12-12 from the copy the validation used and match the repository's `X-Linked-ETag`
    /// for the weights. `.gitattributes` is not part of a checkpoint and is left out.
    public static let qwen35: ModelSource = {
        let revision = "32f3e8ecf65426fc3306969496342d504bfa13f3"
        let files: [ModelManifest.File] = [
            .init(name: "README.md", bytes: 2273, sha256: "49c0a725bdd22705d2d34b93cfe20463b673e3339ce4de8b81a340c05cfef5bc"),
            .init(name: "chat_template.jinja", bytes: 7756, sha256: "a4aee8afcf2e0711942cf848899be66016f8d14a889ff9ede07bca099c28f715"),
            .init(name: "config.json", bytes: 3366, sha256: "f3efc81b2ea8d96a45301037d3ccccbcccdef44a961845c87f286aaddbc6eaaa"),
            .init(name: "model.safetensors.index.json", bytes: 101_944,
                  sha256: "52e534c41f7b97708329c85f762e5882bf48bd5955a422c6ae74eba321e6048a"),
            .init(name: "preprocessor_config.json", bytes: 390,
                  sha256: "27225450ac9c6529872ee1924fcb0962ff5634834f817040f444118116f4e516"),
            .init(name: "processor_config.json", bytes: 1300, sha256: "14932921ca485d458a04dafd8069fbb0a4505622a48208d19ed247115801385b"),
            .init(name: "tokenizer.json", bytes: 19_989_343, sha256: "87a7830d63fcf43bf241c3c5242e96e62dd3fdc29224ca26fed8ea333db72de4"),
            .init(name: "tokenizer_config.json", bytes: 1139, sha256: "e98f1901ac6f0adff67b1d540bfa0c36ac1a0cf59eb72ed78146ef89aafa1182"),
            .init(name: "video_preprocessor_config.json", bytes: 385,
                  sha256: "7768af27c1fafa9cc9011c1dc20067e03f8915e03b63504550e11d5066986d13"),
            .init(name: "vocab.json", bytes: 6_722_759, sha256: "ce99b4cb2983d118806ce0a8b777a35b093e2000a503ebde25853284c9dfa003"),
            .init(name: "model.safetensors", bytes: 3_034_300_695,
                  sha256: "5fb9acd0246866381cf8c5c354c6db1019f6498eec4ccb4f5edcc71ffeacb2db"),
        ]
        return ModelSource(
            manifest: ModelManifest(modelID: "mlx-community/Qwen3.5-4B-MLX-4bit", revision: revision, license: "Apache-2.0",
                                    files: files),
            baseURL: URL(string: "https://huggingface.co/mlx-community/Qwen3.5-4B-MLX-4bit/resolve/\(revision)")!,
            chunkBytes: 32 * 1024 * 1024,
            directoryName: "Qwen3.5-4B-MLX-4bit")
    }()
}
