// hs-sound-eval — forward-only offline evaluation of the Window 2 sound recognition pipeline.
//
// Runs local audio files through the production SoundRecognitionEngine (same copy → analyzer →
// detector path as the app, Apple's built-in classifier), records every confirmed event and a
// few window-level score statistics, and writes JSON summaries. No training, no network.
//
// Usage (from packages/HearingSenseKit):
//   swift run -c release hs-sound-eval labels
//   swift run -c release hs-sound-eval evaluate --window 1.5 [--pad SECONDS] [--libri 500] [--gtzan 300] [--out DIR]
//   (--pad: trailing silence after each clip, default = one window; see `run`;
//    --gtzan-holdout: GTZAN clips disjoint from the standard subset)
//   swift run -c release hs-sound-eval clips --dir DIR [--pad SECONDS] [--window 1.5] [--overlap 0.5] [--out DIR]
//   (Window 10: every wav/aiff/flac under DIR through the same pipeline; ESC-50 file names
//    `<fold>-<src>-<take>-<class>.wav` are grouped by class and scored against the kind the
//    alert test expects; other files are listed with their events only)
//
// Ground truth is clip-level and only as strong as the datasets allow:
// - LibriSpeech dev-clean, macOS TTS: read speech only (speech present; music, alarms absent).
// - GTZAN: music (vocals possible, so "speech" on GTZAN is not scored as an error).
// - DEMAND ch01: scene recordings with no event annotations (rates only, not accuracy).
import AVFAudio
import Foundation
import HearingSenseDomain
import SoundEventDetection

// MARK: - Datasets

enum Truth: String, Codable {
    case speechOnly, music, scene
}

struct Clip {
    var dataset: String
    var group: String
    var url: URL
    var truth: Truth
}

let repositoryRoot: URL = {
    var url = URL(fileURLWithPath: #filePath)
    for _ in 0 ..< 5 { url.deleteLastPathComponent() }  // main.swift → repository root
    return url
}()

func files(under directory: URL, extension ext: String) -> [URL] {
    guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil) else { return [] }
    return enumerator.compactMap { $0 as? URL }
        .filter { $0.pathExtension.lowercased() == ext && !$0.lastPathComponent.hasPrefix("._") }
        .sorted { $0.path < $1.path }
}

/// Deterministic, evenly spaced subset (every k-th item of the sorted list).
func evenSubset<T>(_ items: [T], count: Int) -> [T] {
    guard count > 0 else { return [] }
    guard count < items.count else { return items }
    let step = Double(items.count) / Double(count)
    return (0 ..< count).map { items[Int(Double($0) * step)] }
}

/// - Parameter gtzanHoldout: use GTZAN clips that are *not* in the standard subset (for checking
///   rules that were tuned on the standard subset).
func datasetClips(libri: Int, gtzan: Int, gtzanHoldout: Bool = false) -> [Clip] {
    let data = repositoryRoot.appending(path: "data")
    var clips: [Clip] = []
    let libriFiles = files(under: data.appending(path: "noise/librispeech"), extension: "flac")
    clips += evenSubset(libriFiles, count: libri).map {
        Clip(dataset: "librispeech", group: "dev-clean", url: $0, truth: .speechOnly)
    }
    clips += files(under: data.appending(path: "test_signals"), extension: "aiff").map {
        Clip(dataset: "tts", group: "macos-say", url: $0, truth: .speechOnly)
    }
    let gtzanRoot = data.appending(path: "gtzan/genres")
    let genres = ((try? FileManager.default.contentsOfDirectory(atPath: gtzanRoot.path)) ?? [])
        .filter { !$0.hasPrefix(".") }.sorted()
    for genre in genres {
        let genreFiles = files(under: gtzanRoot.appending(path: genre), extension: "wav")
        let perGenre = max(gtzan / max(genres.count, 1), 1)
        var pool = genreFiles
        if gtzanHoldout {
            let standard = Set(evenSubset(genreFiles, count: perGenre))
            pool = genreFiles.filter { !standard.contains($0) }
        }
        clips += evenSubset(pool, count: perGenre).map {
            Clip(dataset: "gtzan", group: genre, url: $0, truth: .music)
        }
    }
    for scene in ["DLIVING", "PCAFETER", "PSTATION", "STRAFFIC"] {
        let url = data.appending(path: "noise/demand/\(scene)/\(scene)/ch01.wav")
        if FileManager.default.fileExists(atPath: url.path) {
            clips.append(Clip(dataset: "demand", group: scene, url: url, truth: .scene))
        }
    }
    return clips
}

// MARK: - Running one clip through the production engine

struct EventRecord: Codable {
    var kind: String
    var category: String
    var primaryLabel: String
    var audioStart: Double
    var audioConfirmed: Double
    var audioLastObserved: Double
    var peakScore: Double
    var supportingWindows: Int
    var quality: String
}

struct ClipResult: Codable {
    var dataset: String
    var group: String
    var file: String
    var truth: Truth
    var duration: Double
    var windows: Int
    var events: [EventRecord]
    /// Best score per window for selected kinds, for threshold analysis.
    var speechScores: [Double]
    var musicScores: [Double]
    var alertScores: [Double]
    var failures: [String]
}

let alertKinds: Set<String> = ["siren", "vehicle_horn", "alarm", "reverse_beeps", "bicycle_bell"]

/// - Parameter padding: seconds of digital silence appended after the file. A file that ends
///   right after a sound gives the analyzer fewer windows than a live stream would (where audio
///   simply continues), so short clips would otherwise be under-counted.
func run(_ clip: Clip, engine: SoundRecognitionEngine, padding: Double,
         iterator: inout AsyncStream<SoundRecognitionOutput>.Iterator) async throws -> ClipResult
{
    let file = try AVAudioFile(forReading: clip.url)
    let format = file.processingFormat
    let chunk = AVAudioFrameCount((format.sampleRate * 0.1).rounded())  // 100 ms, like the iPhone tap
    engine.captureDidStart(format: format)
    var position: AVAudioFramePosition = 0
    while position < file.length {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { break }
        try file.read(into: buffer, frameCount: chunk)
        if buffer.frameLength == 0 { break }
        engine.captureDidReceive(buffer, at: AVAudioTime(sampleTime: position, atRate: format.sampleRate))
        position += AVAudioFramePosition(buffer.frameLength)
    }
    let paddingEnd = position + AVAudioFramePosition(padding * format.sampleRate)
    while position < paddingEnd {
        guard let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { break }
        silence.frameLength = chunk  // zero-initialized
        engine.captureDidReceive(silence, at: AVAudioTime(sampleTime: position, atRate: format.sampleRate))
        position += AVAudioFramePosition(chunk)
    }
    engine.captureDidStop()
    engine.endSession()

    let taxonomy = engine.taxonomy
    var result = ClipResult(dataset: clip.dataset, group: clip.group, file: clip.url.lastPathComponent, truth: clip.truth,
                            duration: Double(file.length) / format.sampleRate, windows: 0, events: [],
                            speechScores: [], musicScores: [], alertScores: [], failures: [])
    while let output = await iterator.next() {
        switch output {
        case .frame(let report):
            result.windows += 1
            func best(_ match: (SoundKindDefinition) -> Bool) -> Double {
                report.frame.predictions.filter { match(taxonomy.definition(for: $0.label)) }
                    .map(\.score.rawValue).max() ?? 0
            }
            result.speechScores.append(best { $0.kind.id == "speech" })
            result.musicScores.append(best { $0.kind.id == "music" })
            result.alertScores.append(best { alertKinds.contains($0.kind.id) })
        case .event(.started(let event)):
            result.events.append(EventRecord(
                kind: event.kind.id, category: event.category.rawValue, primaryLabel: event.primaryLabel.rawValue,
                audioStart: event.audioStart, audioConfirmed: event.audioConfirmed,
                audioLastObserved: event.audioLastObserved, peakScore: event.evidence.peakScore.rawValue,
                supportingWindows: event.evidence.supportingWindows, quality: event.quality.description))
        case .event(.ended(let event)):
            if let index = result.events.lastIndex(where: { $0.kind == event.kind.id }) {
                result.events[index].audioLastObserved = event.audioLastObserved
                result.events[index].peakScore = event.evidence.peakScore.rawValue
                result.events[index].supportingWindows = event.evidence.supportingWindows
                result.events[index].primaryLabel = event.primaryLabel.rawValue
                result.events[index].quality = event.quality.description
            }
        case .failure(let message):
            result.failures.append(message)
        case .sessionEnded:
            return result
        case .event(.updated), .analyzerStarted:
            break
        }
    }
    return result
}

// MARK: - Metrics

/// Wilson score interval for a binomial proportion (95 %).
func wilson(_ successes: Int, _ total: Int) -> [Double] {
    guard total > 0 else { return [0, 0] }
    let z = 1.959964, n = Double(total), p = Double(successes) / n
    let centre = (p + z * z / (2 * n)) / (1 + z * z / n)
    let margin = z * sqrt(p * (1 - p) / n + z * z / (4 * n * n)) / (1 + z * z / n)
    return [max(0, centre - margin), min(1, centre + margin)]
}

func percentile(_ values: [Double], _ q: Double) -> Double? {
    guard !values.isEmpty else { return nil }
    let sorted = values.sorted()
    return sorted[min(Int((q * Double(sorted.count)).rounded(.up)) - 1, sorted.count - 1).clamped(0, sorted.count - 1)]
}

extension Int {
    func clamped(_ low: Int, _ high: Int) -> Int { Swift.min(Swift.max(self, low), high) }
}

struct Rate: Codable {
    var hits: Int
    var total: Int
    var rate: Double
    var ci95: [Double]
    init(_ hits: Int, _ total: Int) {
        self.hits = hits
        self.total = total
        rate = total > 0 ? Double(hits) / Double(total) : 0
        ci95 = wilson(hits, total)
    }
}

struct DetectionSummary: Codable {
    var clips: Int
    var audioHours: Double
    var recall: Rate
    var timeToConfirmMedian: Double?
    var timeToConfirmP90: Double?
    var windowsAtOrAboveEnter: Double  // fraction of windows with score ≥ the kind's enter threshold
}

struct EventRateSummary: Codable {
    var audioHours: Double
    var clipsWithEvent: Rate
    var eventsPerHour: Double
    var kinds: [String: Int]
}

struct Summary: Codable {
    var configuration: [String: Double]
    var platform: String
    var date: String
    var wallSeconds: Double
    var audioSeconds: Double
    var speechOnSpeechOnly: DetectionSummary
    var musicOnGTZAN: DetectionSummary
    var musicPerGenre: [String: Rate]
    var musicOnSpeechOnly: EventRateSummary
    var alertsOnSpeechOnly: EventRateSummary
    var impactsOnSpeechOnly: EventRateSummary
    var alertsOnGTZAN: EventRateSummary
    var otherKindsOnSpeechOnly: [String: Int]
    var demand: [String: [String: Double]]  // scene → kind → events per hour
    var demandAlerts: [String: [String]]  // scene → alert events (label @ time)
    var windowAlertScoreAbove05: [String: Double]  // dataset → fraction of windows with an alert label ≥ 0.5
}

func detection(_ results: [ClipResult], kind: String, enter: Double, scores: (ClipResult) -> [Double]) -> DetectionSummary {
    let hits = results.compactMap { $0.events.first { $0.kind == kind } }
    let latencies = hits.map(\.audioConfirmed)
    let allScores = results.flatMap(scores)
    return DetectionSummary(clips: results.count, audioHours: results.reduce(0) { $0 + $1.duration } / 3600,
                            recall: Rate(hits.count, results.count),
                            timeToConfirmMedian: percentile(latencies, 0.5), timeToConfirmP90: percentile(latencies, 0.9),
                            windowsAtOrAboveEnter: allScores.isEmpty ? 0
                                : Double(allScores.filter { $0 >= enter }.count) / Double(allScores.count))
}

func eventRate(_ results: [ClipResult], where match: (EventRecord) -> Bool) -> EventRateSummary {
    let hours = results.reduce(0) { $0 + $1.duration } / 3600
    let events = results.flatMap { $0.events.filter(match) }
    return EventRateSummary(audioHours: hours,
                            clipsWithEvent: Rate(results.filter { $0.events.contains(where: match) }.count, results.count),
                            eventsPerHour: hours > 0 ? Double(events.count) / hours : 0,
                            kinds: Dictionary(grouping: events, by: \.kind).mapValues(\.count))
}

// MARK: - Window 10: a folder of clips (ESC-50 alert classes)

/// ESC-50 class code → (class name, the kind id the alert test expects). Classes outside this
/// table are negatives: an icon at most, never an alert-kind confirmation.
let esc50AlertClasses: [Int: (name: String, kind: String)] = [
    42: ("siren", "siren"), 43: ("car_horn", "vehicle_horn"), 37: ("clock_alarm", "alarm"),
    39: ("glass_breaking", "glass_breaking"), 30: ("door_wood_knock", "door"),
]
let esc50ClassNames: [Int: String] = [
    0: "dog", 1: "rooster", 2: "pig", 3: "cow", 4: "frog", 5: "cat", 6: "hen", 7: "insects", 8: "sheep", 9: "crow",
    10: "rain", 11: "sea_waves", 12: "crackling_fire", 13: "crickets", 14: "chirping_birds", 15: "water_drops",
    16: "wind", 17: "pouring_water", 18: "toilet_flush", 19: "thunderstorm", 20: "crying_baby", 21: "sneezing",
    22: "clapping", 23: "breathing", 24: "coughing", 25: "footsteps", 26: "laughing", 27: "brushing_teeth",
    28: "snoring", 29: "drinking_sipping", 30: "door_wood_knock", 31: "mouse_click", 32: "keyboard_typing",
    33: "door_wood_creaks", 34: "can_opening", 35: "washing_machine", 36: "vacuum_cleaner", 37: "clock_alarm",
    38: "clock_tick", 39: "glass_breaking", 40: "helicopter", 41: "chainsaw", 42: "siren", 43: "car_horn",
    44: "engine", 45: "train", 46: "church_bells", 47: "airplane", 48: "fireworks", 49: "hand_saw",
]
/// Kinds whose confirmation can become an alert (urgent or high in Balanced mode, see
/// `AttentionPolicy`): a confirmation of one of these on a negative clip is a possible false alert.
let alertWorthyKinds: Set<String> = ["siren", "vehicle_horn", "alarm", "glass_breaking", "door", "reverse_beeps", "bicycle_bell"]

/// ESC-50 class code of `<fold>-<src>-<take>-<class>.wav`, or nil for any other name.
func esc50Class(of fileName: String) -> Int? {
    let stem = (fileName as NSString).deletingPathExtension
    let parts = stem.split(separator: "-")
    guard parts.count == 4, let fold = Int(parts[0]), (1 ... 5).contains(fold), parts[2].count == 1,
          let code = Int(parts[3]), esc50ClassNames[code] != nil else { return nil }
    return code
}

struct ClassSummary: Codable {
    var className: String
    var expectedKind: String?
    var clips: Int
    /// Clips with a confirmed event of the expected kind (alert classes only).
    var expectedKindConfirmed: Rate?
    var timeToConfirmMedian: Double?
    var timeToConfirmP90: Double?
    /// Clips with a confirmed alert-worthy kind other than the expected one (negatives: any).
    var otherAlertKindClips: Int
    var confirmedKinds: [String: Int]
    var confirmedLabels: [String: Int]
}

struct ClipsSummary: Codable {
    var configuration: [String: Double]
    var platform: String
    var date: String
    var directory: String
    var wallSeconds: Double
    var audioSeconds: Double
    var clips: Int
    var esc50Clips: Int
    var alertClasses: [ClassSummary]
    var negativeClasses: [ClassSummary]
    /// Confirmed alert-worthy kinds on all negative ESC-50 clips, label → count.
    var alertKindsOnNegatives: [String: Int]
    var alertKindConfirmationsOnNegativesPerHour: Double
    var failures: Int
}

func evaluateClips(directory: URL, window: Double, overlap: Double, padding: Double, outDirectory: URL) async throws {
    let configuration = ClassifierConfiguration(windowDuration: window, overlapFactor: overlap, backlogLimit: nil)
    var policy = DetectionPolicy.standard
    if arguments.contains("--no-suppressions") { policy.suppressions = [] }
    let engine = SoundRecognitionEngine(configuration: configuration, policy: policy)
    var iterator = engine.outputs.makeAsyncIterator()
    let urls = ["wav", "aiff", "aif", "flac", "m4a", "caf"].flatMap { files(under: directory, extension: $0) }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    guard !urls.isEmpty else {
        print("No audio files under \(directory.path)")
        return
    }
    print("Evaluating \(urls.count) clips under \(directory.path), window \(window) s, overlap \(overlap), pad \(padding) s …")
    let start = Date()
    var results: [ClipResult] = []
    for (index, url) in urls.enumerated() {
        let code = esc50Class(of: url.lastPathComponent)
        let group = code.flatMap { esc50ClassNames[$0] } ?? "other"
        let clip = Clip(dataset: code == nil ? "files" : "esc50", group: group, url: url, truth: .scene)
        do {
            results.append(try await run(clip, engine: engine, padding: padding, iterator: &iterator))
        } catch {
            print("  skipped \(url.lastPathComponent): \(error.localizedDescription)")
        }
        if (index + 1) % 50 == 0 { print("  \(index + 1)/\(urls.count)") }
    }
    let wall = Date().timeIntervalSince(start)

    func summary(for className: String, expectedKind: String?, clips: [ClipResult]) -> ClassSummary {
        let hits = clips.compactMap { clip in expectedKind.flatMap { kind in clip.events.first { $0.kind == kind } } }
        let latencies = hits.map(\.audioConfirmed)
        let others = clips.filter { clip in
            clip.events.contains { alertWorthyKinds.contains($0.kind) && $0.kind != expectedKind }
        }
        var kinds: [String: Int] = [:], labels: [String: Int] = [:]
        for event in clips.flatMap(\.events) {
            kinds[event.kind, default: 0] += 1
            labels[event.primaryLabel, default: 0] += 1
        }
        return ClassSummary(className: className, expectedKind: expectedKind, clips: clips.count,
                            expectedKindConfirmed: expectedKind == nil ? nil : Rate(hits.count, clips.count),
                            timeToConfirmMedian: percentile(latencies, 0.5), timeToConfirmP90: percentile(latencies, 0.9),
                            otherAlertKindClips: others.count, confirmedKinds: kinds, confirmedLabels: labels)
    }
    let esc = results.filter { $0.dataset == "esc50" }
    let byClass = Dictionary(grouping: esc, by: \.group)
    var alertClasses: [ClassSummary] = [], negativeClasses: [ClassSummary] = []
    for (name, clips) in byClass.sorted(by: { $0.key < $1.key }) {
        if let entry = esc50AlertClasses.values.first(where: { $0.name == name }) {
            alertClasses.append(summary(for: name, expectedKind: entry.kind, clips: clips))
        } else {
            negativeClasses.append(summary(for: name, expectedKind: nil, clips: clips))
        }
    }
    let negatives = esc.filter { clip in !esc50AlertClasses.values.contains { $0.name == clip.group } }
    var negativeAlertLabels: [String: Int] = [:]
    for event in negatives.flatMap(\.events) where alertWorthyKinds.contains(event.kind) {
        negativeAlertLabels["\(event.kind)/\(event.primaryLabel)", default: 0] += 1
    }
    let negativeHours = negatives.reduce(0) { $0 + $1.duration } / 3600
    let summary = ClipsSummary(
        configuration: ["windowDuration": window, "overlapFactor": overlap, "hop": configuration.hop,
                        "trailingSilencePadding": padding, "suppressions": Double(policy.suppressions.count)],
        platform: ProcessInfo.processInfo.operatingSystemVersionString, date: Date.now.formatted(.iso8601),
        directory: directory.path, wallSeconds: wall, audioSeconds: results.reduce(0) { $0 + $1.duration },
        clips: results.count, esc50Clips: esc.count, alertClasses: alertClasses, negativeClasses: negativeClasses,
        alertKindsOnNegatives: negativeAlertLabels,
        alertKindConfirmationsOnNegativesPerHour: negativeHours > 0
            ? Double(negativeAlertLabels.values.reduce(0, +)) / negativeHours : 0,
        failures: results.reduce(0) { $0 + $1.failures.count })

    try FileManager.default.createDirectory(at: outDirectory, withIntermediateDirectories: true)
    try JSONEncoder.pretty.encode(summary).write(to: outDirectory.appending(path: "clips_summary.json"))
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let lines = try results.map { result -> String in
        var compact = result
        compact.speechScores = []
        compact.musicScores = []
        compact.alertScores = []
        return String(decoding: try encoder.encode(compact), as: UTF8.self)
    }
    try lines.joined(separator: "\n").write(to: outDirectory.appending(path: "clips.jsonl"), atomically: true, encoding: .utf8)

    // Readable report.
    func pad(_ text: String, _ width: Int) -> String { text.padding(toLength: max(width, text.count), withPad: " ", startingAt: 0) }
    print("")
    print(pad("class", 18) + pad("clips", 7) + pad("expected kind", 16) + pad("confirmed", 12) + pad("median s", 10) + "other alert kinds")
    for item in alertClasses {
        let confirmed = item.expectedKindConfirmed.map { "\($0.hits)/\($0.total)" } ?? "-"
        let median = item.timeToConfirmMedian.map { String(format: "%.2f", $0) } ?? "-"
        print(pad(item.className, 18) + pad("\(item.clips)", 7) + pad(item.expectedKind ?? "-", 16) + pad(confirmed, 12)
            + pad(median, 10) + "\(item.otherAlertKindClips)")
    }
    for item in negativeClasses {
        print(pad(item.className, 18) + pad("\(item.clips)", 7) + pad("(negative)", 16) + pad("-", 12) + pad("-", 10)
            + "\(item.otherAlertKindClips)")
    }
    for result in results where result.dataset == "files" {
        let events = result.events.map { "\($0.kind)[\($0.primaryLabel)]@\(String(format: "%.2f", $0.audioConfirmed))" }
        print("  \(result.file): " + (events.isEmpty ? "no event" : events.joined(separator: ", ")))
    }
    if !negatives.isEmpty {
        print("Alert-worthy confirmations on \(negatives.count) negative clips: "
            + (negativeAlertLabels.isEmpty ? "none" : negativeAlertLabels.sorted { $0.key < $1.key }.map { "\($0.key) ×\($0.value)" }.joined(separator: ", ")))
    }
    print("Wrote \(outDirectory.path) (\(Int(wall)) s wall for \(Int(summary.audioSeconds)) s of audio; \(summary.failures) failures)")
}

// MARK: - Commands

func evaluate(window: Double, overlap: Double = 0.5, padding: Double, libri: Int, gtzan: Int, gtzanHoldout: Bool, outDirectory: URL) async throws {
    let configuration = ClassifierConfiguration(windowDuration: window, overlapFactor: overlap, backlogLimit: nil)
    var policy = DetectionPolicy.standard
    if arguments.contains("--no-suppressions") { policy.suppressions = [] }
    let engine = SoundRecognitionEngine(configuration: configuration, policy: policy)
    var iterator = engine.outputs.makeAsyncIterator()
    let clips = datasetClips(libri: libri, gtzan: gtzan, gtzanHoldout: gtzanHoldout)
    print("Evaluating \(clips.count) clips, window \(window) s, overlap \(overlap) …")
    let start = Date()
    var results: [ClipResult] = []
    for (index, clip) in clips.enumerated() {
        do {
            results.append(try await run(clip, engine: engine, padding: padding, iterator: &iterator))
        } catch {
            print("  skipped \(clip.url.lastPathComponent): \(error.localizedDescription)")
        }
        if (index + 1) % 100 == 0 { print("  \(index + 1)/\(clips.count)") }
    }
    let wall = Date().timeIntervalSince(start)

    let speechOnly = results.filter { $0.truth == .speechOnly }
    let music = results.filter { $0.truth == .music }
    let taxonomy = engine.taxonomy
    let speechEnter = policy.rule(for: taxonomy.definition(for: "speech")).enterScore
    let musicEnter = policy.rule(for: taxonomy.definition(for: "music")).enterScore
    let alertCategories: Set<String> = [SoundCategory.alerts.rawValue]

    var demand: [String: [String: Double]] = [:]
    var demandAlerts: [String: [String]] = [:]
    for result in results where result.truth == .scene {
        let hours = result.duration / 3600
        demand[result.group] = Dictionary(grouping: result.events, by: \.kind).mapValues { Double($0.count) / hours }
        demandAlerts[result.group] = result.events.filter { alertCategories.contains($0.category) }
            .map { "\($0.primaryLabel)@\(Int($0.audioStart))s peak \(String(format: "%.2f", $0.peakScore))" }
    }
    var windowAlerts: [String: Double] = [:]
    for (dataset, group) in Dictionary(grouping: results, by: \.dataset) {
        let scores = group.flatMap(\.alertScores)
        windowAlerts[dataset] = scores.isEmpty ? 0 : Double(scores.filter { $0 >= 0.5 }.count) / Double(scores.count)
    }
    var otherKinds: [String: Int] = [:]
    for event in speechOnly.flatMap(\.events) where event.kind != "speech" { otherKinds[event.kind, default: 0] += 1 }

    let summary = Summary(
        configuration: ["windowDuration": window, "overlapFactor": overlap, "hop": configuration.hop,
                        "trailingSilencePadding": padding, "gtzanHoldout": gtzanHoldout ? 1 : 0,
                        "suppressions": Double(policy.suppressions.count)],
        platform: ProcessInfo.processInfo.operatingSystemVersionString,
        date: Date.now.formatted(.iso8601),
        wallSeconds: wall,
        audioSeconds: results.reduce(0) { $0 + $1.duration },
        speechOnSpeechOnly: detection(speechOnly, kind: "speech", enter: speechEnter, scores: \.speechScores),
        musicOnGTZAN: detection(music, kind: "music", enter: musicEnter, scores: \.musicScores),
        musicPerGenre: Dictionary(grouping: music, by: \.group).mapValues { group in
            Rate(group.filter { $0.events.contains { $0.kind == "music" } }.count, group.count)
        },
        musicOnSpeechOnly: eventRate(speechOnly) { $0.kind == "music" },
        alertsOnSpeechOnly: eventRate(speechOnly) { alertCategories.contains($0.category) },
        impactsOnSpeechOnly: eventRate(speechOnly) { $0.category == SoundCategory.impacts.rawValue },
        alertsOnGTZAN: eventRate(music) { alertCategories.contains($0.category) },
        otherKindsOnSpeechOnly: otherKinds,
        demand: demand,
        demandAlerts: demandAlerts,
        windowAlertScoreAbove05: windowAlerts)

    try FileManager.default.createDirectory(at: outDirectory, withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let tag = "window_\(String(format: "%.1f", window))"
    try encoder.encode(summary).write(to: outDirectory.appending(path: "summary_\(tag).json"))
    encoder.outputFormatting = [.sortedKeys]
    let lines = try results.map { result -> String in
        var compact = result
        compact.speechScores = []
        compact.musicScores = []
        compact.alertScores = []
        return String(decoding: try encoder.encode(compact), as: UTF8.self)
    }
    try lines.joined(separator: "\n").write(to: outDirectory.appending(path: "clips_\(tag).jsonl"), atomically: true,
                                            encoding: .utf8)
    print(String(decoding: try JSONEncoder.pretty.encode(summary), as: UTF8.self))
    print("Wrote \(outDirectory.path) (\(Int(wall)) s wall for \(Int(summary.audioSeconds)) s of audio)")
}

extension JSONEncoder {
    static var pretty: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> String? {
    arguments.firstIndex(of: name).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
}

switch arguments.first {
case "labels":
    let catalog = try SoundClassifierCatalog.load()
    print(catalog.reportText(platform: "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)"))
case "evaluate":
    let window = Double(option("--window") ?? "1.5") ?? 1.5
    let out = option("--out").map { URL(fileURLWithPath: $0) }
        ?? repositoryRoot.appending(path: "results/sound_eval_window2")
    let padding = Double(option("--pad") ?? "") ?? window
    let overlap = Double(option("--overlap") ?? "0.5") ?? 0.5
    try await evaluate(window: window, overlap: overlap, padding: padding, libri: Int(option("--libri") ?? "500") ?? 500,
                       gtzan: Int(option("--gtzan") ?? "300") ?? 300,
                       gtzanHoldout: arguments.contains("--gtzan-holdout"), outDirectory: out)
case "clips":
    guard let dir = option("--dir") else {
        print("usage: hs-sound-eval clips --dir DIR [--window 1.5] [--overlap 0.5] [--pad S] [--no-suppressions] [--out DIR]")
        exit(2)
    }
    let window = Double(option("--window") ?? "1.5") ?? 1.5
    let overlap = Double(option("--overlap") ?? "0.5") ?? 0.5
    let padding = Double(option("--pad") ?? "") ?? window
    let out = option("--out").map { URL(fileURLWithPath: $0) }
        ?? repositoryRoot.appending(path: "results/sound_eval_clips")
    try await evaluateClips(directory: URL(fileURLWithPath: dir), window: window, overlap: overlap, padding: padding,
                            outDirectory: out)
default:
    print("usage: hs-sound-eval labels | evaluate [--window 1.5] [--overlap 0.5] [--pad S] [--libri 500] [--gtzan 300] [--gtzan-holdout] [--no-suppressions] [--out DIR]")
    print("       hs-sound-eval clips --dir DIR [--window 1.5] [--overlap 0.5] [--pad S] [--no-suppressions] [--out DIR]")
}
