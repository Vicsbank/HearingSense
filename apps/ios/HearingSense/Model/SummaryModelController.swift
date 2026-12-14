import ConversationUnderstanding
import ModelDelivery
import Network
import Observation
import SwiftUI
import UserNotifications

/// The summary model's checkpoint in the app: whether it is installed, the download with its
/// progress, and the user's choices about it.
///
/// The checkpoint (Qwen3.5-4B, about 3.1 GB) is not in the app bundle. The first-launch guide and
/// Settings > Summary Model offer the download; until it is installed, or when the user skips it,
/// summaries are written by Apple's on-device model (`SummarizationCoordinator`'s fallback).
/// The download asks the model's host for the checkpoint's files and sends nothing else.
///
/// The app does not touch the network until the user asks for the download: the download session
/// and the connection monitor are created then (`connectionForDownload`, `start`), or at launch
/// only when a download the user asked for earlier is still going on. On iPhones that ask "Allow
/// Hearing Sense to use wireless data?", the question therefore follows the user's own tap on
/// Download instead of covering the first screen (seen on the iPhone 17, 2026-12-13).
@MainActor
@Observable
final class SummaryModelController {
    static let shared = SummaryModelController()

    enum Connection: Equatable {
        case wifi
        /// Cellular, a personal hotspot, or Low Data Mode: the user is asked first.
        case metered
        case offline
    }

    private(set) var snapshot: ModelDownloader.Snapshot
    private(set) var connection = Connection.offline
    /// The user asked for the download and it is not finished (it continues after a relaunch).
    private(set) var isRequested: Bool
    /// The user allowed this download on a metered connection.
    private(set) var allowsCellular: Bool
    /// Apple's on-device model can write summaries on this iPhone right now (asked through the
    /// package's engine: the app opens no model session of its own).
    private(set) var appleModelIsAvailable = false

    @ObservationIgnored private let root: URL?
    @ObservationIgnored private var downloader: ModelDownloader?
    @ObservationIgnored private var monitor: NWPathMonitor?
    @ObservationIgnored private var connectionWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var backgroundCompletion: (() -> Void)?

    private static let requestedKey = "hs.summaryModel.downloadRequested"
    private static let cellularKey = "hs.summaryModel.cellularAllowed"
    static let backgroundSessionIdentifier = "org.hearingsense.HearingSense.model-download"

    /// Pieces requested at a time while the app is on screen (see
    /// `ModelDownloader.setConcurrentPieces`). Debug builds: `--hs-model-pieces <n>`, 0 for all.
    static let foregroundPieces: Int? = {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "--hs-model-pieces"), arguments.indices.contains(index + 1),
           let count = Int(arguments[index + 1])
        {
            return count > 0 ? count : nil
        }
        #endif
        return 4
    }()

    /// The checkpoint to download. Debug builds can use the checkpoint's small files only
    /// (27 MB, `--hs-model-source small`) to walk through the download without 3 GB.
    static let source: ModelSource = {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "--hs-model-source"), arguments.indices.contains(index + 1),
           arguments[index + 1] == "small"
        {
            var source = ModelSource.qwen35
            source.manifest.files.removeAll { $0.name == "model.safetensors" }
            source.chunkBytes = 2 * 1024 * 1024
            source.directoryName = "Debug-SmallFiles"
            return source
        }
        #endif
        return .qwen35
    }()

    /// The checkpoint needs about 3.6 GB of process memory while it loads (measured in Window 9
    /// on an iPhone with 8 GB). iPhones with less memory are not offered the download.
    static var deviceCanRunModel: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        ProcessInfo.processInfo.physicalMemory >= 7_000_000_000
        #endif
    }


    private init() {
        isRequested = defaults.bool(forKey: Self.requestedKey)
        allowsCellular = defaults.bool(forKey: Self.cellularKey)
        let source = Self.source
        root = ModelStore.defaultRoot(for: source)
        // What is on disk, read without the network.
        if let root {
            let store = ModelStore(source: source, root: root)
            let installed = store.isInstalled
            snapshot = .init(phase: installed ? .installed : .idle,
                             completedBytes: installed ? source.manifest.totalBytes : store.completedBytes,
                             totalBytes: source.manifest.totalBytes)
        } else {
            snapshot = .init(phase: .idle, completedBytes: 0, totalBytes: source.manifest.totalBytes)
        }
        // A download the user asked for goes on after a relaunch.
        if isRequested, snapshot.phase != .installed {
            connect()
            downloader?.start(policy: policy)
        }
        Task { await refreshAppleModelAvailability() }
        #if DEBUG
        // Device measurements (docs/decisions.md D4): `--hs-model-download` starts the download
        // at launch and writes its progress to stderr; with `--hs-model-reset`, from nothing.
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--hs-model-download") {
            logsProgress = true
            Task {
                if arguments.contains("--hs-model-reset") { await delete() }
                start(allowCellular: false)
            }
        }
        #endif
    }

    #if DEBUG
    @ObservationIgnored private var logsProgress = false
    #endif

    /// Creates the download session and the connection monitor (once). From here on the app uses
    /// the network.
    private func connect() {
        guard downloader == nil, let root else { return }
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.backgroundSessionIdentifier)
        configuration.sessionSendsLaunchEvents = true
        configuration.isDiscretionary = false
        configuration.httpMaximumConnectionsPerHost = 4
        configuration.timeoutIntervalForResource = 7 * 24 * 3600
        let downloader = ModelDownloader(source: Self.source, root: root, configuration: configuration)
        self.downloader = downloader
        downloader.onChange = { [weak self] snapshot in
            Task { @MainActor in self?.received(snapshot) }
        }
        downloader.onBackgroundEventsFinished = { [weak self] in
            Task { @MainActor in
                self?.backgroundCompletion?()
                self?.backgroundCompletion = nil
            }
        }
        let monitor = NWPathMonitor()
        self.monitor = monitor
        monitor.pathUpdateHandler = { [weak self] path in
            let connection: Connection = path.status != .satisfied ? .offline
                : (path.isExpensive || path.isConstrained || path.usesInterfaceType(.cellular)) ? .metered : .wifi
            Task { @MainActor in self?.connectionChanged(to: connection) }
        }
        monitor.start(queue: DispatchQueue(label: "org.hearingsense.network-path"))

        // On screen a few pieces at a time; before the app leaves the screen the session gets
        // every remaining piece, because it continues without the app only with tasks it has.
        downloader.setConcurrentPieces(UIApplication.shared.applicationState == .active ? Self.foregroundPieces : nil)
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak downloader] _ in
            downloader?.setConcurrentPieces(nil)
        }
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak downloader] _ in
            downloader?.setConcurrentPieces(Self.foregroundPieces)
        }
    }

    /// The connection a download would use now, for the question about a metered connection.
    /// Called when the user taps Download: this is the app's first use of the network.
    func connectionForDownload() async -> Connection {
        if monitor == nil {
            connect()
            // The monitor reports the current path right after it starts.
            await withCheckedContinuation { continuation in
                connectionWaiters.append(continuation)
                Task {
                    try? await Task.sleep(for: .seconds(1))
                    resumeConnectionWaiters()
                }
            }
        }
        return connection
    }

    private func resumeConnectionWaiters() {
        let waiters = connectionWaiters
        connectionWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }

    var isInstalled: Bool { snapshot.phase == .installed }
    var isActive: Bool { snapshot.phase == .downloading || snapshot.phase == .verifying }
    var totalBytes: Int64 { snapshot.totalBytes }
    var remainingBytes: Int64 { max(0, snapshot.totalBytes - snapshot.completedBytes) }

    private var policy: ModelDownloader.NetworkPolicy {
        .init(allowsCellular: allowsCellular, allowsConstrained: allowsCellular)
    }

    func refreshAppleModelAvailability() async {
        appleModelIsAvailable = await AppleFoundationSummarizationEngine().isAvailable()
    }

    // MARK: Commands

    /// Starts or continues the download. `allowCellular` is the user's answer to the metered-
    /// connection question; on Wi-Fi it is false.
    func start(allowCellular: Bool) {
        allowsCellular = allowCellular
        isRequested = true
        defaults.set(allowCellular, forKey: Self.cellularKey)
        defaults.set(true, forKey: Self.requestedKey)
        connect()
        downloader?.start(policy: policy)
    }

    func pause() {
        isRequested = false
        defaults.set(false, forKey: Self.requestedKey)
        downloader?.pause()
    }

    /// Deletes the checkpoint and any partial download; summaries then come from Apple's model.
    func delete() async {
        isRequested = false
        defaults.set(false, forKey: Self.requestedKey)
        if let downloader {
            await downloader.remove()
        } else if let root {
            // Nothing is being downloaded in this launch: the files are removed without a session.
            ModelStore(source: Self.source, root: root).removeEverything()
            snapshot = .init(phase: .idle, completedBytes: 0, totalBytes: snapshot.totalBytes)
        }
    }

    /// iOS relaunched the app for the background session's events.
    func handleBackgroundEvents(completion: @escaping () -> Void) {
        backgroundCompletion = completion
        connect()
    }

    // MARK: Changes

    private func received(_ new: ModelDownloader.Snapshot) {
        let old = snapshot
        snapshot = new
        #if DEBUG
        if logsProgress {
            fputs("hs-model t=\(String(format: "%.2f", Date().timeIntervalSince1970)) phase=\(new.phase) bytes=\(new.completedBytes)\n", stderr)
        }
        #endif
        guard new.phase != old.phase else { return }
        switch new.phase {
        case .installed:
            isRequested = false
            defaults.set(false, forKey: Self.requestedKey)
            if old.phase == .downloading || old.phase == .verifying { notifyIfInBackground(installed: true) }
        case .failed(let failure):
            // A lost connection is retried when the network is back; anything else waits for the user.
            if failure != .network {
                isRequested = false
                defaults.set(false, forKey: Self.requestedKey)
                notifyIfInBackground(installed: false)
            }
        case .idle, .downloading, .verifying:
            break
        }
    }

    private func connectionChanged(to new: Connection) {
        let old = connection
        connection = new
        resumeConnectionWaiters()
        guard new != old, new != .offline, isRequested, case .failed(.network) = snapshot.phase else { return }
        // Wi-Fi is back, or a metered connection the user allowed.
        if new == .wifi || allowsCellular { downloader?.start(policy: policy) }
    }

    // MARK: Notification

    /// The one notification the app sends: the download finished (or stopped) while the app was
    /// not on screen. Only when the user allowed notifications.
    private func notifyIfInBackground(installed: Bool) {
        guard UIApplication.shared.applicationState != .active else { return }
        Task {
            let center = UNUserNotificationCenter.current()
            guard await center.notificationSettings().authorizationStatus == .authorized else { return }
            let content = UNMutableNotificationContent()
            content.title = installed ? "Summary model ready" : "Summary model download stopped"
            content.body = installed
                ? "Summaries are now written by the downloaded on-device model."
                : "Open Hearing Sense to continue the download."
            try? await center.add(UNNotificationRequest(identifier: "hs.summaryModel.download", content: content, trigger: nil))
        }
    }
}

/// Receives the background download session's wake-up.
final class HearingSenseAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void)
    {
        guard identifier == SummaryModelController.backgroundSessionIdentifier else {
            completionHandler()
            return
        }
        Task { @MainActor in SummaryModelController.shared.handleBackgroundEvents(completion: completionHandler) }
    }
}

extension Int64 {
    /// "3.06 GB", "27 MB": decimal units, as Settings shows storage.
    var formattedAsFileSize: String {
        formatted(.byteCount(style: .file, spellsOutZero: false))
    }
}
