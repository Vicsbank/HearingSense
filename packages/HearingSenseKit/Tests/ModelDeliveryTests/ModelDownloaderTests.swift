import CryptoKit
import Foundation
@testable import ModelDelivery
import Testing

// MARK: - A server in the test process

/// What the stub server holds and how it misbehaves. One per test, found by host name.
final class StubServer: @unchecked Sendable {
    private let lock = NSLock()
    private var files: [String: Data]
    private var requests: [(file: String, range: String?)] = []
    /// Requests (counted from 0, in arrival order) that fail with a network error.
    var failingRequests: Range<Int> = 0 ..< 0
    /// Every request for this file fails with a network error.
    var unreachableFile: String?
    /// Ranged requests are answered with the whole file and status 200.
    var ignoresRanges = false
    var status = 0
    /// Answers wait until `release()`: the transfers stay under way.
    var holdsAnswers = false
    private var held: [() -> Void] = []

    init(files: [String: Data]) { self.files = files }

    var requestCount: Int { lock.withLock { requests.count } }
    var requestedRanges: [String?] { lock.withLock { requests.map(\.range) } }
    func replace(_ name: String, with data: Data) { lock.withLock { files[name] = data } }

    /// Sends the answer now, or keeps it until `release()`.
    func deliver(_ send: @escaping () -> Void) {
        let sendNow = lock.withLock {
            if holdsAnswers { held.append(send) }
            return !holdsAnswers
        }
        if sendNow { send() }
    }

    /// Sends every held answer and holds no further ones.
    func release() {
        let waiting = lock.withLock {
            holdsAnswers = false
            defer { held.removeAll() }
            return held
        }
        waiting.forEach { $0() }
    }

    enum Answer {
        case failure
        case response(status: Int, headers: [String: String], body: Data)
    }

    func answer(_ request: URLRequest) -> Answer {
        lock.withLock {
            let name = request.url?.lastPathComponent ?? ""
            let range = request.value(forHTTPHeaderField: "Range")
            let number = requests.count
            requests.append((name, range))
            if failingRequests.contains(number) || unreachableFile == name { return .failure }
            guard let data = files[name] else { return .response(status: 404, headers: [:], body: Data()) }
            if status != 0 { return .response(status: status, headers: [:], body: Data()) }
            guard let range, !ignoresRanges else { return .response(status: 200, headers: [:], body: data) }
            let bounds = range.dropFirst("bytes=".count).split(separator: "-").compactMap { Int($0) }
            guard bounds.count == 2, bounds[0] <= bounds[1], bounds[1] < data.count else {
                return .response(status: 416, headers: [:], body: Data())
            }
            return .response(status: 206, headers: ["Content-Range": "bytes \(bounds[0])-\(bounds[1])/\(data.count)"],
                             body: data.subdata(in: bounds[0] ..< bounds[1] + 1))
        }
    }

    private static let registryLock = NSLock()
    nonisolated(unsafe) private static var registry: [String: StubServer] = [:]

    static func register(_ server: StubServer) -> URL {
        let host = UUID().uuidString.lowercased() + ".test"
        registryLock.withLock { registry[host] = server }
        return URL(string: "https://\(host)/model")!
    }

    static func server(for url: URL?) -> StubServer? {
        guard let host = url?.host() else { return nil }
        return registryLock.withLock { registry[host] }
    }
}

final class StubProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { StubServer.server(for: request.url) != nil }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let server = StubServer.server(for: request.url), let url = request.url else { return }
        let answer = server.answer(request)
        server.deliver { [self] in
            switch answer {
            case .failure:
                client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            case .response(let status, let headers, let body):
                let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: body)
                client?.urlProtocolDidFinishLoading(self)
            }
        }
    }
}

// MARK: - Fixtures

/// Deterministic bytes that are not the same in every piece.
func fixtureData(_ count: Int, seed: UInt8) -> Data {
    Data((0 ..< count).map { UInt8(truncatingIfNeeded: ($0 &* 31) &+ ($0 >> 8) &+ Int(seed)) })
}

func sha256(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

struct Fixture {
    let files: [String: Data]
    let server: StubServer
    let source: ModelSource
    let root: URL

    /// Three files: one smaller than a piece, one of exactly two pieces, one of four and a bit.
    init(chunkBytes: Int64 = 1000) {
        let contents: [(String, Data)] = [
            ("config.json", fixtureData(300, seed: 1)),
            ("tokenizer.json", fixtureData(2000, seed: 2)),
            ("model.safetensors", fixtureData(4321, seed: 3)),
        ]
        files = Dictionary(uniqueKeysWithValues: contents)
        server = StubServer(files: files)
        let manifest = ModelManifest(modelID: "test/model", revision: String(repeating: "a", count: 40), license: "Apache-2.0",
                                     files: contents.map { .init(name: $0.0, bytes: Int64($0.1.count), sha256: sha256($0.1)) })
        source = ModelSource(manifest: manifest, baseURL: StubServer.register(server), chunkBytes: chunkBytes,
                             directoryName: "TestModel")
        root = FileManager.default.temporaryDirectory.appendingPathComponent("hs-model-tests-" + UUID().uuidString, isDirectory: true)
            .appendingPathComponent("Models/TestModel", isDirectory: true)
    }

    func makeDownloader(capacity: Int64? = nil, attempts: Int = 1) -> (ModelDownloader, Recorder) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        let downloader = ModelDownloader(source: source, root: root, configuration: configuration,
                                         availableCapacity: { capacity })
        downloader.maximumAttempts = attempts
        let recorder = Recorder()
        downloader.onChange = { recorder.record($0) }
        return (downloader, recorder)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: root.deletingLastPathComponent().deletingLastPathComponent()) }
}

/// Collects snapshots and lets a test wait for a phase.
final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var snapshots: [ModelDownloader.Snapshot] = []

    func record(_ snapshot: ModelDownloader.Snapshot) { lock.withLock { snapshots.append(snapshot) } }
    var all: [ModelDownloader.Snapshot] { lock.withLock { snapshots } }

    /// The first snapshot after `start` that is neither downloading nor verifying.
    func settled(after count: Int = 0, timeout: TimeInterval = 10) async -> ModelDownloader.Snapshot? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let found = all.dropFirst(count).first { $0.phase != .downloading && $0.phase != .verifying && $0.phase != .idle }
            if let found { return found }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return nil
    }
}

// MARK: - Tests

@Suite struct ModelSourceTests {
    @Test func piecesCoverEveryFileExactlyOnce() {
        let fixture = Fixture()
        for file in fixture.source.manifest.files {
            let chunks = fixture.source.chunks(of: file)
            #expect(chunks.first?.range.lowerBound == 0)
            #expect(chunks.last?.range.upperBound == file.bytes)
            for (earlier, later) in zip(chunks, chunks.dropFirst()) { #expect(earlier.range.upperBound == later.range.lowerBound) }
            #expect(chunks.reduce(0) { $0 + $1.bytes } == file.bytes)
            #expect(chunks.allSatisfy { $0.bytes <= fixture.source.chunkBytes })
        }
        #expect(fixture.source.chunks(of: fixture.source.manifest.files[0]).map(\.isWholeFile) == [true])
        #expect(fixture.source.chunks(of: fixture.source.manifest.files[1]).count == 2)
        #expect(fixture.source.chunks(of: fixture.source.manifest.files[2]).count == 5)
    }

    @Test func aTaskIsRecognizedByItsDescription() {
        let source = Fixture().source
        for chunk in source.allChunks {
            #expect(ModelSource.Chunk.parse(taskDescription: chunk.taskDescription, in: source) == chunk)
        }
        #expect(ModelSource.Chunk.parse(taskDescription: "9|model.safetensors", in: source) == nil)
        #expect(ModelSource.Chunk.parse(taskDescription: "0|other.bin", in: source) == nil)
        #expect(ModelSource.Chunk.parse(taskDescription: nil, in: source) == nil)
    }

    /// The shipped manifest: what the app will download.
    @Test func theQwenManifestIsTheValidatedCheckpoint() {
        let source = ModelSource.qwen35
        #expect(source.manifest.isWellFormed)
        #expect(source.manifest.revision == "32f3e8ecf65426fc3306969496342d504bfa13f3")
        #expect(source.manifest.license == "Apache-2.0")
        #expect(source.manifest.totalBytes == 3_061_131_350)
        for required in ["config.json", "tokenizer.json", "tokenizer_config.json", "model.safetensors.index.json", "model.safetensors"] {
            #expect(source.manifest.files.contains { $0.name == required })
        }
        #expect(source.baseURL.scheme == "https")
        #expect(source.baseURL.absoluteString.hasSuffix(source.manifest.revision))
        #expect(source.allChunks.count == 101)
    }

    @Test func unsafeManifestsAreRefused() {
        func manifest(_ name: String, bytes: Int64 = 1, sha: String = String(repeating: "0", count: 64)) -> ModelManifest {
            ModelManifest(modelID: "m", revision: "r", license: "l", files: [.init(name: name, bytes: bytes, sha256: sha)])
        }
        #expect(manifest("weights.bin").isWellFormed)
        #expect(!manifest("../weights.bin").isWellFormed)
        #expect(!manifest("a/b").isWellFormed)
        #expect(!manifest(".hidden").isWellFormed)
        #expect(!manifest(ModelManifest.fileName).isWellFormed)
        #expect(!manifest("weights.bin", bytes: 0).isWellFormed)
        #expect(!manifest("weights.bin", sha: "abc").isWellFormed)
    }
}

@Suite struct ModelDownloaderTests {
    @Test func aCheckpointIsDownloadedVerifiedAndInstalled() async throws {
        let fixture = Fixture()
        defer { fixture.cleanUp() }
        let (downloader, recorder) = fixture.makeDownloader()
        defer { downloader.invalidate() }
        #expect(await downloader.snapshot().phase == .idle)
        downloader.start(policy: .wifiOnly)
        let end = await recorder.settled()
        #expect(end?.phase == .installed)
        #expect(end?.completedBytes == fixture.source.manifest.totalBytes)

        let installed = downloader.store.installedDirectory
        for (name, data) in fixture.files {
            #expect(try Data(contentsOf: installed.appendingPathComponent(name)) == data)
        }
        // The folder holds the manifest's files and the manifest, nothing else, and no leftovers.
        let names = try Set(FileManager.default.contentsOfDirectory(atPath: installed.path))
        #expect(names == Set(fixture.files.keys).union([ModelManifest.fileName]))
        let written = try JSONDecoder().decode(ModelManifest.self, from: Data(contentsOf: installed.appendingPathComponent(ModelManifest.fileName)))
        #expect(written == fixture.source.manifest)
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.root.path) == [fixture.source.manifest.revision])
        // One request per piece: 1 + 2 + 5.
        #expect(fixture.server.requestCount == 8)
        #expect(fixture.server.requestedRanges.filter { $0 == nil }.count == 1)
        #expect(fixture.server.requestedRanges.contains("bytes=4000-4320"))
        // Progress never went backwards.
        let progress = recorder.all.map(\.completedBytes)
        #expect(progress == progress.sorted())
    }

    @Test func anInterruptedDownloadContinuesWithTheMissingPieces() async throws {
        let fixture = Fixture()
        defer { fixture.cleanUp() }
        fixture.server.failingRequests = 3 ..< 6
        let (downloader, recorder) = fixture.makeDownloader()
        downloader.start(policy: .wifiOnly)
        let first = await recorder.settled()
        #expect(first?.phase == .failed(.network))
        let kept = try #require(first).completedBytes
        #expect(kept > 0 && kept < fixture.source.manifest.totalBytes)
        #expect(!downloader.store.isInstalled)
        #expect(downloader.store.missingChunks().count == 3)
        downloader.invalidate()

        // A new process: only what is missing is asked for.
        let (second, secondRecorder) = fixture.makeDownloader()
        defer { second.invalidate() }
        let before = await second.snapshot()
        #expect(before.phase == .idle)
        #expect(before.completedBytes == kept)
        second.start(policy: .wifiOnly)
        #expect(await secondRecorder.settled()?.phase == .installed)
        #expect(fixture.server.requestCount == 8 + 3)
        for (name, data) in fixture.files {
            #expect(try Data(contentsOf: second.store.installedDirectory.appendingPathComponent(name)) == data)
        }
    }

    /// Polls until `condition` holds; false after the timeout.
    private func eventually(timeout: TimeInterval = 5, _ condition: () async -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return await condition()
    }

    /// Seen on the iPhone 17: a pause in the middle of the download threw away every piece that
    /// was under way. Pausing keeps the transfers; continuing asks for nothing twice.
    @Test func pausingKeepsTheTransfersAndContinuingAsksForNothingTwice() async throws {
        let fixture = Fixture()
        defer { fixture.cleanUp() }
        fixture.server.holdsAnswers = true
        let (downloader, recorder) = fixture.makeDownloader()
        defer { downloader.invalidate() }
        downloader.start(policy: .wifiOnly)
        #expect(await eventually { fixture.server.requestCount == 8 })

        downloader.pause()
        #expect(await eventually { await downloader.snapshot().phase == .idle })
        // The answers arrive while the download is paused: nothing is installed behind the user's back.
        fixture.server.release()
        try await Task.sleep(for: .milliseconds(200))
        #expect(await downloader.snapshot().phase == .idle)
        #expect(!downloader.store.isInstalled)

        let before = recorder.all.count
        downloader.start(policy: .wifiOnly)
        #expect(await recorder.settled(after: before)?.phase == .installed)
        #expect(fixture.server.requestCount == 8)
        for (name, data) in fixture.files {
            #expect(try Data(contentsOf: downloader.store.installedDirectory.appendingPathComponent(name)) == data)
        }
    }

    /// The user allowed cellular while the download was paused: the paused transfers were asked
    /// for under the old rule and are requested again under the new one.
    @Test func aChangedCellularChoiceAppliesToPausedTransfers() async {
        let fixture = Fixture()
        defer { fixture.cleanUp() }
        fixture.server.holdsAnswers = true
        let (downloader, recorder) = fixture.makeDownloader()
        defer { downloader.invalidate() }
        downloader.start(policy: .wifiOnly)
        #expect(await eventually { fixture.server.requestCount == 8 })
        downloader.pause()
        #expect(await eventually { await downloader.snapshot().phase == .idle })
        fixture.server.release()

        let before = recorder.all.count
        downloader.start(policy: .init(allowsCellular: true, allowsConstrained: true))
        #expect(await recorder.settled(after: before)?.phase == .installed)
        #expect(fixture.server.requestCount == 16)
    }

    @Test func piecesAreRequestedAFewAtATimeUntilTheAppHandsThemAllOver() async {
        let fixture = Fixture()
        defer { fixture.cleanUp() }
        fixture.server.holdsAnswers = true
        let (downloader, recorder) = fixture.makeDownloader()
        defer { downloader.invalidate() }
        downloader.setConcurrentPieces(2)
        downloader.start(policy: .wifiOnly)
        #expect(await eventually { fixture.server.requestCount == 2 })
        try? await Task.sleep(for: .milliseconds(150))
        #expect(fixture.server.requestCount == 2)

        // The app leaves the screen: every remaining piece goes to the session now.
        downloader.setConcurrentPieces(nil)
        #expect(await eventually { fixture.server.requestCount == 8 })
        fixture.server.release()
        #expect(await recorder.settled()?.phase == .installed)
        #expect(fixture.server.requestCount == 8)
    }

    @Test func aFewPiecesAtATimeStillInstallTheWholeCheckpoint() async throws {
        let fixture = Fixture()
        defer { fixture.cleanUp() }
        let (downloader, recorder) = fixture.makeDownloader()
        defer { downloader.invalidate() }
        downloader.setConcurrentPieces(3)
        downloader.start(policy: .wifiOnly)
        #expect(await recorder.settled()?.phase == .installed)
        #expect(fixture.server.requestCount == 8)
        for (name, data) in fixture.files {
            #expect(try Data(contentsOf: downloader.store.installedDirectory.appendingPathComponent(name)) == data)
        }
    }

    /// One piece cannot be fetched: with a few at a time, the others are not requested forever
    /// and the download ends with the failure.
    @Test func aPieceThatKeepsFailingEndsAWindowedDownload() async {
        let fixture = Fixture()
        defer { fixture.cleanUp() }
        fixture.server.unreachableFile = "config.json"
        let (downloader, recorder) = fixture.makeDownloader(attempts: 2)
        defer { downloader.invalidate() }
        downloader.setConcurrentPieces(2)
        downloader.start(policy: .wifiOnly)
        #expect(await recorder.settled()?.phase == .failed(.network))
        #expect(!downloader.store.isInstalled)
    }

    @Test func aFailedPieceIsTriedAgainBeforeGivingUp() async {
        let fixture = Fixture()
        defer { fixture.cleanUp() }
        fixture.server.failingRequests = 0 ..< 2
        let (downloader, recorder) = fixture.makeDownloader(attempts: 3)
        defer { downloader.invalidate() }
        downloader.start(policy: .wifiOnly)
        #expect(await recorder.settled()?.phase == .installed)
        #expect(fixture.server.requestCount == 10)

        let unreachable = Fixture()
        defer { unreachable.cleanUp() }
        unreachable.server.unreachableFile = "config.json"
        let (second, secondRecorder) = unreachable.makeDownloader(attempts: 3)
        defer { second.invalidate() }
        second.start(policy: .wifiOnly)
        #expect(await secondRecorder.settled()?.phase == .failed(.network))
        #expect(unreachable.server.requestCount == 7 + 3)
    }

    @Test func aFileWithTheWrongContentIsNeverInstalled() async throws {
        let fixture = Fixture()
        defer { fixture.cleanUp() }
        var tampered = try #require(fixture.files["model.safetensors"])
        tampered[2500] ^= 0xFF
        fixture.server.replace("model.safetensors", with: tampered)
        let (downloader, recorder) = fixture.makeDownloader()
        defer { downloader.invalidate() }
        downloader.start(policy: .wifiOnly)
        #expect(await recorder.settled()?.phase == .failed(.corrupt))
        #expect(!downloader.store.isInstalled)
        #expect(!FileManager.default.fileExists(atPath: downloader.store.installedDirectory.path))
        // The bad file is gone entirely; the good ones are kept.
        #expect(downloader.store.missingChunks().map(\.file) == Array(repeating: "model.safetensors", count: 5))

        fixture.server.replace("model.safetensors", with: try #require(fixture.files["model.safetensors"]))
        let seen = recorder.all.count
        downloader.start(policy: .wifiOnly)
        #expect(await recorder.settled(after: seen)?.phase == .installed)
        #expect(fixture.server.requestCount == 8 + 5)
    }

    @Test func aServerThatIgnoresRangesOrAnswersWithAnErrorIsNotTrusted() async {
        let fixture = Fixture()
        defer { fixture.cleanUp() }
        fixture.server.ignoresRanges = true
        let (downloader, recorder) = fixture.makeDownloader()
        defer { downloader.invalidate() }
        downloader.start(policy: .wifiOnly)
        #expect(await recorder.settled()?.phase == .failed(.server))
        // Only the file that needs no range arrived.
        #expect(downloader.store.missingChunks().count == 7)

        let failing = Fixture()
        defer { failing.cleanUp() }
        failing.server.status = 503
        let (second, secondRecorder) = failing.makeDownloader()
        defer { second.invalidate() }
        second.start(policy: .wifiOnly)
        #expect(await secondRecorder.settled()?.phase == .failed(.server))
        #expect(second.store.completedBytes == 0)
    }

    @Test func nothingIsRequestedWithoutEnoughFreeSpace() async {
        let fixture = Fixture()
        defer { fixture.cleanUp() }
        let (downloader, recorder) = fixture.makeDownloader(capacity: 6000)
        defer { downloader.invalidate() }
        downloader.spaceMargin = 100
        downloader.start(policy: .wifiOnly)
        #expect(await recorder.settled()?.phase == .failed(.insufficientSpace))
        #expect(fixture.server.requestCount == 0)

        let (roomy, roomyRecorder) = fixture.makeDownloader(capacity: 6721)
        defer { roomy.invalidate() }
        roomy.spaceMargin = 100
        roomy.start(policy: .wifiOnly)
        #expect(await roomyRecorder.settled()?.phase == .installed)
    }

    @Test func theCellularChoiceIsOnEveryRequest() {
        let fixture = Fixture()
        defer { fixture.cleanUp() }
        let (downloader, _) = fixture.makeDownloader()
        defer { downloader.invalidate() }
        for chunk in fixture.source.allChunks {
            let wifi = downloader.request(for: chunk, policy: .wifiOnly)
            #expect(!wifi.allowsCellularAccess)
            #expect(!wifi.allowsExpensiveNetworkAccess)
            #expect(!wifi.allowsConstrainedNetworkAccess)
            let cellular = downloader.request(for: chunk, policy: .init(allowsCellular: true))
            #expect(cellular.allowsCellularAccess)
            #expect(cellular.allowsExpensiveNetworkAccess)
            #expect(!cellular.allowsConstrainedNetworkAccess)
            #expect(wifi.url?.scheme == "https")
            #expect((wifi.value(forHTTPHeaderField: "Range") == nil) == chunk.isWholeFile)
            // Nothing that identifies the user or the device.
            let headers = Set((wifi.allHTTPHeaderFields ?? [:]).keys)
            #expect(headers.isSubset(of: ["Range", "Accept-Encoding"]))
            #expect(wifi.url?.query() == nil)
        }
    }

    @Test func removingDeletesTheCheckpointAndEveryPartialDownload() async {
        let fixture = Fixture()
        defer { fixture.cleanUp() }
        let (downloader, recorder) = fixture.makeDownloader()
        defer { downloader.invalidate() }
        downloader.start(policy: .wifiOnly)
        #expect(await recorder.settled()?.phase == .installed)
        #expect(downloader.store.bytesOnDisk > fixture.source.manifest.totalBytes)
        await downloader.remove()
        let after = await downloader.snapshot()
        #expect(after.phase == .idle)
        #expect(after.completedBytes == 0)
        #expect(downloader.store.bytesOnDisk == 0)
        #expect(!downloader.store.isInstalled)
    }

    @Test func anInstalledCheckpointIsNotDownloadedAgain() async {
        let fixture = Fixture()
        defer { fixture.cleanUp() }
        let (first, recorder) = fixture.makeDownloader()
        first.start(policy: .wifiOnly)
        #expect(await recorder.settled()?.phase == .installed)
        first.invalidate()
        let (second, secondRecorder) = fixture.makeDownloader()
        defer { second.invalidate() }
        #expect(await second.snapshot().phase == .installed)
        second.start(policy: .wifiOnly)
        #expect(await secondRecorder.settled()?.phase == .installed)
        #expect(fixture.server.requestCount == 8)
    }
}

@Suite struct ModelStoreTests {
    /// Puts every piece of the fixture on disk, as the downloader would.
    private func storeAllParts(_ fixture: Fixture, in store: ModelStore) throws {
        for chunk in fixture.source.allChunks {
            let data = try #require(fixture.files[chunk.file]).subdata(in: Int(chunk.range.lowerBound) ..< Int(chunk.range.upperBound))
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try data.write(to: temporary)
            try store.store(chunk, from: temporary)
        }
    }

    @Test func aPieceOfTheWrongSizeIsRefused() throws {
        let fixture = Fixture()
        defer { fixture.cleanUp() }
        let store = ModelStore(source: fixture.source, root: fixture.root)
        let chunk = fixture.source.allChunks[1]
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data(count: Int(chunk.bytes) - 1).write(to: temporary)
        #expect(throws: ModelStore.Failure.corrupt(file: chunk.file)) { try store.store(chunk, from: temporary) }
        #expect(!store.hasPart(chunk))
        #expect(store.completedBytes == 0)
    }

    /// The app was terminated while a file was being joined: the pieces already appended are gone
    /// from the pieces folder, and the rest must still give the right file.
    @Test func aCutOffAssemblyContinues() throws {
        let fixture = Fixture()
        defer { fixture.cleanUp() }
        let store = ModelStore(source: fixture.source, root: fixture.root)
        try storeAllParts(fixture, in: store)
        #expect(store.missingChunks().isEmpty)

        // Stop after two pieces of the first multi-piece file have been appended.
        var appended = 0
        #expect(throws: CancellationError.self) {
            try store.assembleCompleteFiles(isCancelled: {
                appended += 1
                return appended == 6 // config.json (1), tokenizer.json (2), then two pieces of the weights
            })
        }
        let total = fixture.source.manifest.totalBytes
        #expect(store.completedBytes == total)
        #expect(store.missingChunks().isEmpty)
        // A torn append: a few stray bytes after the last whole piece.
        let assembling = store.incomingDirectory.appendingPathComponent("model.safetensors.assembling")
        if FileManager.default.fileExists(atPath: assembling.path) {
            let handle = try FileHandle(forWritingTo: assembling)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data([1, 2, 3]))
            try handle.close()
        }
        try store.assembleCompleteFiles()
        #expect(try store.installIfComplete())
        for (name, data) in fixture.files {
            #expect(try Data(contentsOf: store.installedDirectory.appendingPathComponent(name)) == data)
        }
        #expect(store.isInstalled)
        #expect(store.completedBytes == total)
    }

    @Test func installationWaitsForEveryFile() throws {
        let fixture = Fixture()
        defer { fixture.cleanUp() }
        let store = ModelStore(source: fixture.source, root: fixture.root)
        for chunk in fixture.source.allChunks where chunk.file != "tokenizer.json" {
            let data = try #require(fixture.files[chunk.file]).subdata(in: Int(chunk.range.lowerBound) ..< Int(chunk.range.upperBound))
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try data.write(to: temporary)
            try store.store(chunk, from: temporary)
        }
        try store.assembleCompleteFiles()
        #expect(try !store.installIfComplete())
        #expect(!store.isInstalled)
        #expect(store.missingChunks().map(\.file) == ["tokenizer.json", "tokenizer.json"])
        #expect(store.completedBytes == fixture.source.manifest.totalBytes - 2000)
    }
}

/// Against the real server. Off by default (`swift test` must not need a network):
/// `HS_NETWORK_TESTS=1 swift test --filter LiveServerTests`. Fetches the checkpoint's small files
/// only (27 MB), in 4 MB pieces, so that ranged requests go through the host's redirects.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["HS_NETWORK_TESTS"] == "1"))
struct LiveServerTests {
    @Test(.timeLimit(.minutes(5))) func theSmallFilesOfTheRealCheckpointArriveInPiecesAndVerify() async throws {
        var source = ModelSource.qwen35
        source.manifest.files.removeAll { $0.name == "model.safetensors" }
        source.chunkBytes = 4 * 1024 * 1024
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hs-live-" + UUID().uuidString, isDirectory: true)
            .appendingPathComponent("Models/Live", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent().deletingLastPathComponent()) }
        let downloader = ModelDownloader(source: source, root: root, configuration: .ephemeral)
        defer { downloader.invalidate() }
        let recorder = Recorder()
        downloader.onChange = { recorder.record($0) }
        let started = Date()
        downloader.start(policy: .init(allowsCellular: true))
        let end = await recorder.settled(timeout: 280)
        #expect(end?.phase == .installed)
        #expect(downloader.store.isInstalled)
        print("Live download: \(source.manifest.totalBytes) bytes in \(source.allChunks.count) pieces, "
            + "\(String(format: "%.1f", Date().timeIntervalSince(started))) s")
    }
}
