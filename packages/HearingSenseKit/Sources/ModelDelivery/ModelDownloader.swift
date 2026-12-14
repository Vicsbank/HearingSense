import Foundation

/// Downloads a checkpoint piece by piece, verifies it and installs it.
///
/// - **Resumable.** Every piece is its own download task. Pieces that arrived stay on disk; after
///   an interruption (no network, the app was terminated, the user paused) `start` asks only for
///   what is missing.
/// - **Background.** Works with a background `URLSessionConfiguration`: tasks go on while the app
///   is suspended, and a new instance with the same session identifier takes over the tasks that
///   are still running (`start` does not duplicate them).
/// - **Verified.** A file is used only when its SHA-256 is the manifest's. Nothing is installed
///   until every file passed.
/// - **Network policy.** Each request carries the user's choice about cellular data.
///
/// Nothing but the HTTP requests for the manifest's files leaves the device: no identifier, no
/// account, no user data.
public final class ModelDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    public enum Failure: String, Error, Hashable, Sendable {
        /// The connection failed or was lost.
        case network
        /// The server did not send what was asked for (status, size).
        case server
        /// A file's checksum did not match; it was deleted and will be downloaded again.
        case corrupt
        case disk
        case insufficientSpace
    }

    public enum Phase: Hashable, Sendable {
        /// Not installed and not downloading. `completedBytes > 0` means a download was begun.
        case idle
        case downloading
        case verifying
        case installed
        case failed(Failure)
    }

    public struct Snapshot: Hashable, Sendable {
        public var phase: Phase
        public var completedBytes: Int64
        public var totalBytes: Int64

        public init(phase: Phase, completedBytes: Int64, totalBytes: Int64) {
            self.phase = phase
            self.completedBytes = completedBytes
            self.totalBytes = totalBytes
        }

        public var fraction: Double { totalBytes > 0 ? min(1, Double(completedBytes) / Double(totalBytes)) : 0 }
    }

    public struct NetworkPolicy: Hashable, Sendable {
        /// Cellular and other networks iOS marks as expensive (a personal hotspot).
        public var allowsCellular: Bool
        /// Low Data Mode.
        public var allowsConstrained: Bool

        public init(allowsCellular: Bool, allowsConstrained: Bool = false) {
            self.allowsCellular = allowsCellular
            self.allowsConstrained = allowsConstrained
        }

        public static let wifiOnly = NetworkPolicy(allowsCellular: false)
    }

    public let source: ModelSource
    public let store: ModelStore
    /// Free space needed beyond the bytes still to download.
    public var spaceMargin: Int64 = 300 * 1024 * 1024
    /// Attempts per piece within one `start` before the download is reported as failed. (A
    /// background session also retries by itself.)
    public var maximumAttempts = 3
    /// Called on the downloader's queue whenever the snapshot changes (progress at most a few
    /// times per second).
    public var onChange: (@Sendable (Snapshot) -> Void)?
    /// A background session delivered all its events (`urlSessionDidFinishEvents`).
    public var onBackgroundEventsFinished: (@Sendable () -> Void)?

    private let queue = DispatchQueue(label: "org.hearingsense.model-download")
    private var session: URLSession!
    private let availableCapacity: @Sendable () -> Int64?

    // All of the following on `queue`.
    private var phase = Phase.idle
    private var policy = NetworkPolicy.wifiOnly
    private var wantsDownload = false
    private var running: [Int: ModelSource.Chunk] = [:]
    private var inFlightBytes: [Int: Int64] = [:]
    private var attempts: [ModelSource.Chunk: Int] = [:]
    private var pendingFailure: Failure?
    private var chunkFailures: [ModelSource.Chunk: Failure] = [:]
    private var lastProgressEmission = Date.distantPast
    private var lastEmitted: Snapshot?
    private var isFinishing = false
    /// At most this many pieces are requested at a time; nil hands every missing piece to the
    /// session at once.
    private var concurrentPieces: Int?

    /// - Parameter configuration: a background configuration in the app; any other in tests.
    /// - Parameter availableCapacity: free bytes on the volume of `root`; nil when unknown.
    public init(source: ModelSource, root: URL, configuration: URLSessionConfiguration,
                availableCapacity: (@Sendable () -> Int64?)? = nil)
    {
        precondition(source.manifest.isWellFormed, "model manifest is not well formed")
        self.source = source
        store = ModelStore(source: source, root: root)
        self.availableCapacity = availableCapacity ?? {
            let values = try? root.deletingLastPathComponent().deletingLastPathComponent()
                .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            return values?.volumeAvailableCapacityForImportantUsage
        }
        super.init()
        let delegateQueue = OperationQueue()
        delegateQueue.maxConcurrentOperationCount = 1
        delegateQueue.underlyingQueue = queue
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: delegateQueue)
        queue.async { [self] in
            if store.isInstalled { phase = .installed }
            // Tasks of an earlier process (background session) are still running: this is a download.
            session.getAllTasks { [self] tasks in
                queue.async { [self] in
                    self.adopt(tasks, resume: false)
                    // Transfers that an earlier process left running go on; paused ones stay paused.
                    if tasks.contains(where: { $0.state == .running && self.running[$0.taskIdentifier] != nil }),
                       self.phase == .idle
                    {
                        self.wantsDownload = true
                        self.phase = .downloading
                    }
                    self.emit(force: true)
                }
            }
        }
    }

    // MARK: Commands

    /// The current state, read from disk and from the running tasks.
    public func snapshot() async -> Snapshot {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.makeSnapshot()) }
        }
    }

    /// Begins or continues the download. Safe to call again at any time (a changed policy applies
    /// to the pieces requested from then on).
    public func start(policy: NetworkPolicy) {
        queue.async { [self] in
            self.policy = policy
            guard !store.isInstalled else {
                phase = .installed
                emit(force: true)
                return
            }
            wantsDownload = true
            attempts.removeAll()
            chunkFailures.removeAll()
            pendingFailure = nil
            session.getAllTasks { [self] tasks in
                queue.async { [self] in
                    adopt(tasks, resume: true)
                    enqueueMissing()
                }
            }
        }
    }

    /// Stops the transfers and keeps what has arrived, including the part of every piece that is
    /// under way: the tasks are suspended, not cancelled, and `start` resumes them. (On the
    /// iPhone 17 the session ran all 101 pieces at once over one HTTP/2 connection; cancelling
    /// them at 865 MB left 6.8 MB.)
    public func pause() {
        queue.async { [self] in
            wantsDownload = false
            session.getAllTasks { tasks in tasks.forEach { $0.suspend() } }
            if phase == .downloading || phase == .verifying { phase = .idle }
            emit(force: true)
        }
    }

    /// How many pieces are requested at a time; nil for all missing pieces at once.
    ///
    /// While the app is on screen a small number keeps the loss small when the process is ended
    /// (pieces finish one after another instead of all at the very end). Before the app leaves
    /// the screen it passes nil: a background session continues without the app, but only with
    /// the tasks it already has.
    public func setConcurrentPieces(_ limit: Int?) {
        queue.async { [self] in
            concurrentPieces = limit.map { max(1, $0) }
            if wantsDownload, phase == .downloading { enqueueMissing() }
        }
    }

    /// Stops and deletes the checkpoint with every partial download.
    public func remove() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                wantsDownload = false
                cancelTasks()
                store.removeEverything()
                phase = .idle
                emit(force: true)
                continuation.resume()
            }
        }
    }

    /// Ends the session's delegate cycle. For tests; the app keeps one downloader for its lifetime.
    public func invalidate() {
        session.invalidateAndCancel()
    }

    // MARK: Requests

    func request(for chunk: ModelSource.Chunk, policy: NetworkPolicy) -> URLRequest {
        var request = URLRequest(url: source.baseURL.appendingPathComponent(chunk.file))
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.allowsCellularAccess = policy.allowsCellular
        request.allowsExpensiveNetworkAccess = policy.allowsCellular
        request.allowsConstrainedNetworkAccess = policy.allowsConstrained
        // The bytes are stored as they are and checked against the manifest.
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if !chunk.isWholeFile {
            request.setValue("bytes=\(chunk.range.lowerBound)-\(chunk.range.upperBound - 1)", forHTTPHeaderField: "Range")
        }
        return request
    }

    /// Takes over the session's tasks: those of an earlier process, and those `pause` suspended.
    /// With `resume`, suspended ones go on, unless they were requested under another network
    /// policy (the user has since allowed or disallowed cellular): those are requested again.
    private func adopt(_ tasks: [URLSessionTask], resume: Bool) {
        for task in tasks where task.state == .running || task.state == .suspended {
            if running[task.taskIdentifier] == nil {
                guard let chunk = ModelSource.Chunk.parse(taskDescription: task.taskDescription, in: source),
                      !running.values.contains(chunk), !store.hasPart(chunk)
                else {
                    task.cancel()
                    continue
                }
                running[task.taskIdentifier] = chunk
                inFlightBytes[task.taskIdentifier] = task.countOfBytesReceived
            }
            guard resume else { continue }
            if let request = task.originalRequest,
               request.allowsCellularAccess != policy.allowsCellular
               || request.allowsConstrainedNetworkAccess != policy.allowsConstrained
            {
                running[task.taskIdentifier] = nil
                inFlightBytes[task.taskIdentifier] = nil
                task.cancel()
            } else if task.state == .suspended {
                task.resume()
            }
        }
    }

    private func cancelTasks() {
        running.removeAll()
        inFlightBytes.removeAll()
        session.getAllTasks { tasks in tasks.forEach { $0.cancel() } }
    }

    private func enqueueMissing() {
        guard wantsDownload else { return }
        let missing = store.missingChunks()
        let alreadyRunning = Set(running.values)
        var wanted = missing.filter { !alreadyRunning.contains($0) }
        if !wanted.isEmpty {
            let needed = wanted.reduce(Int64(0)) { $0 + $1.bytes } + spaceMargin
            if let capacity = availableCapacity(), capacity < needed {
                wantsDownload = false
                phase = .failed(.insufficientSpace)
                emit(force: true)
                return
            }
        }
        // A piece failed for good: what is under way finishes, nothing new is requested.
        if pendingFailure != nil { wanted = [] }
        if let concurrentPieces { wanted = Array(wanted.prefix(max(0, concurrentPieces - running.count))) }
        for chunk in wanted {
            let task = session.downloadTask(with: request(for: chunk, policy: policy))
            task.taskDescription = chunk.taskDescription
            running[task.taskIdentifier] = chunk
            attempts[chunk, default: 0] += 1
            task.resume()
        }
        if running.isEmpty {
            finish()
        } else {
            phase = .downloading
            emit(force: true)
        }
    }

    // MARK: Completion

    /// No task is running: install, or report why not.
    private func finish() {
        guard wantsDownload, !isFinishing else { return }
        if let failure = pendingFailure, !store.missingChunks().isEmpty {
            wantsDownload = false
            phase = .failed(failure)
            emit(force: true)
            return
        }
        isFinishing = true
        phase = .verifying
        emit(force: true)
        defer { isFinishing = false }
        do {
            try store.assembleCompleteFiles()
            if try store.installIfComplete() {
                wantsDownload = false
                phase = .installed
            } else {
                // Pieces are missing although no task failed (they were removed meanwhile).
                enqueueMissing()
                return
            }
        } catch ModelStore.Failure.corrupt {
            wantsDownload = false
            phase = .failed(.corrupt)
        } catch {
            wantsDownload = false
            phase = .failed(.disk)
        }
        emit(force: true)
    }

    private func makeSnapshot() -> Snapshot {
        let total = source.manifest.totalBytes
        if phase == .installed { return Snapshot(phase: phase, completedBytes: total, totalBytes: total) }
        let inFlight = inFlightBytes.reduce(Int64(0)) { sum, entry in
            sum + min(entry.value, running[entry.key]?.bytes ?? 0)
        }
        return Snapshot(phase: phase, completedBytes: min(total, store.completedBytes + inFlight), totalBytes: total)
    }

    private func emit(force: Bool) {
        let now = Date()
        guard force || now.timeIntervalSince(lastProgressEmission) >= 0.25 else { return }
        let snapshot = makeSnapshot()
        guard force || snapshot != lastEmitted else { return }
        lastProgressEmission = now
        lastEmitted = snapshot
        onChange?(snapshot)
    }

    // MARK: URLSessionDownloadDelegate

    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                           totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64)
    {
        guard running[downloadTask.taskIdentifier] != nil else { return }
        inFlightBytes[downloadTask.taskIdentifier] = totalBytesWritten
        emit(force: false)
    }

    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // The temporary file is gone when this returns: everything about it happens here.
        guard let chunk = running[downloadTask.taskIdentifier]
            ?? ModelSource.Chunk.parse(taskDescription: downloadTask.taskDescription, in: source)
        else { return }
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        // A ranged request answered with the whole file (200) is not what was asked for.
        let statusIsRight = chunk.isWholeFile ? (status == 200 || status == 206) : status == 206
        guard statusIsRight else {
            chunkFailures[chunk] = .server
            return
        }
        do {
            try store.store(chunk, from: location)
            chunkFailures[chunk] = nil
            // The piece now counts as stored: counting its transfer as well until the task's
            // completion arrives would show too much, and then less.
            inFlightBytes[downloadTask.taskIdentifier] = nil
        } catch ModelStore.Failure.corrupt {
            chunkFailures[chunk] = .server
        } catch {
            chunkFailures[chunk] = .disk
        }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let chunk = running.removeValue(forKey: task.taskIdentifier) else { return }
        inFlightBytes[task.taskIdentifier] = nil
        if let error = error as? URLError, error.code == .cancelled { return }
        if !store.hasPart(chunk) {
            let failure = chunkFailures.removeValue(forKey: chunk) ?? (error == nil ? .server : .network)
            if failure != .disk, wantsDownload, attempts[chunk, default: 0] < maximumAttempts {
                // Once more, for this piece only.
                let retry = session.downloadTask(with: request(for: chunk, policy: policy))
                retry.taskDescription = chunk.taskDescription
                running[retry.taskIdentifier] = chunk
                attempts[chunk, default: 0] += 1
                retry.resume()
                return
            }
            // The first failure names the problem; a full disk outranks the others.
            if pendingFailure == nil || failure == .disk { pendingFailure = failure }
        }
        emit(force: false)
        // The next pieces, or the end when nothing is under way.
        if wantsDownload { enqueueMissing() }
    }

    public func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        onBackgroundEventsFinished?()
    }
}
