#if DEBUG
import AVFAudio
import Foundation
import HearingSenseAudio
import SpeakerDiarization
import SpeakerDiarizationRuntime
import UIKit

/// `--hs-diarization-selftest --hs-diarization-mictest <default|measurement> --hs-mic-test-file <name>`
/// (Debug builds, and only where the device test mode allows the microphone): the phone's own
/// microphone records while a known test recording is played to it once from a loudspeaker, in the
/// given audio session mode. Checks whether the level rule for background voices
/// (`SpeakerPresence`) holds with that mode's input processing (automatic gain or none).
///
/// The audio stays in memory and is dropped at the end: nothing is stored, nothing is
/// transcribed. The report (`Documents/hearing-sense-diarization-mictest.txt`) holds times, levels
/// and counts only. Reference: `Documents/diarization-test-v2/<name>.turns.json` and
/// `<name>.background.json`; the recording's delay against the reference is found by trying
/// offsets.
enum DiarizationMicTest {
    static let argument = "--hs-diarization-mictest"
    static let fileName = "hearing-sense-diarization-mictest.txt"
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains(argument) }

    private static func value(after name: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    /// Samples from the input tap (the tap runs on an audio thread).
    /// Not on the main actor: the tap calls it from an audio thread (a main-actor closure there
    /// stops the app).
    private nonisolated final class Collector: @unchecked Sendable {
        private let lock = NSLock()
        private var samples: [Float] = []
        func append(_ buffer: AVAudioPCMBuffer) {
            guard let channel = buffer.floatChannelData?[0] else { return }
            let piece = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
            lock.withLock { samples.append(contentsOf: piece) }
        }
        func take() -> [Float] { lock.withLock { defer { samples = [] }; return samples } }
        var count: Int { lock.withLock { samples.count } }
    }

    static func run() async {
        var lines: [String] = []
        func note(_ line: String) { lines.append(line) }
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let output = documents.appendingPathComponent(fileName)
        func write() { try? lines.joined(separator: "\n").appending("\n").write(to: output, atomically: true, encoding: .utf8) }
        let idleTimerWasDisabled = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = idleTimerWasDisabled }

        let modeName = value(after: argument) ?? "measurement"
        let seconds = value(after: "--hs-mic-test-seconds").flatMap(Double.init) ?? 195
        note("Hearing Sense diarization microphone test · \(Date.now.formatted(.iso8601)) · \(DeviceInfo.summary)")
        note("Microphone: ON for \(Int(seconds)) s, session mode \(modeName). Audio in memory only, not stored, not transcribed.")
        guard !DeviceTestMode.configuration.prohibitsMicrophone, !DeviceTestMode.configuration.prohibitsModelInference else {
            note("NOT RUN: the device test mode prohibits the microphone or model inference.")
            write()
            return
        }
        guard let name = value(after: "--hs-mic-test-file"), let models = SummaryAudioService.bundledModelsDirectory else {
            note("NOT RUN: no --hs-mic-test-file, or no models in the app.")
            write()
            return
        }
        let folder = documents.appendingPathComponent("diarization-test-v2", isDirectory: true)
        let decoder = JSONDecoder()
        guard let reference = (try? Data(contentsOf: folder.appendingPathComponent(name + ".turns.json")))
            .flatMap({ try? decoder.decode([SpeakerTurn].self, from: $0) })
        else {
            note("NOT RUN: no reference turns for \(name).")
            write()
            return
        }
        let background = Set((try? Data(contentsOf: folder.appendingPathComponent(name + ".background.json")))
            .flatMap { try? decoder.decode([Int].self, from: $0) } ?? [])

        // Record.
        let session = AVAudioSession.sharedInstance()
        let engine = AVAudioEngine()
        let collector = Collector()
        var rate = 48000.0
        do {
            try session.setCategory(.playAndRecord, mode: modeName == "default" ? .default : .measurement, options: [.mixWithOthers])
            if let builtIn = session.availableInputs?.first(where: { $0.portType == .builtInMic }) { try session.setPreferredInput(builtIn) }
            try session.setActive(true)
            let format = engine.inputNode.outputFormat(forBus: 0)
            rate = format.sampleRate
            engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: format, block: Self.tap(into: collector))
            try engine.start()
        } catch {
            note("NOT RUN: the microphone could not be started (\(type(of: error))).")
            write()
            return
        }
        note("input: \(session.currentRoute.inputs.map(\.portType.rawValue).joined(separator: ",")), \(Int(rate)) Hz, input gain "
            + (session.isInputGainSettable ? String(format: "%.2f (settable)", session.inputGain) : "not settable"))
        note("recording…")
        write()
        // A second progress file written off the main actor: tells a blocked main thread from a
        // suspended app.
        let side = documents.appendingPathComponent("hearing-sense-diarization-mictest-side.txt")
        let sideTask = Task.detached {
            let start = Date()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                try? "side: \(Int(Date().timeIntervalSince(start))) s, \(collector.count) samples\n".write(to: side, atomically: true, encoding: .utf8)
            }
        }
        defer { sideTask.cancel() }
        // Progress every ten seconds, so that a recording that stands still is seen from outside.
        let began = Date()
        while Date().timeIntervalSince(began) < seconds {
            try? await Task.sleep(for: .seconds(10))
            lines.removeAll { $0.hasPrefix("progress:") }
            note("progress: \(Int(Date().timeIntervalSince(began))) s on the clock, \(format(Double(collector.count) / rate)) s of audio, "
                + "app \(UIApplication.shared.applicationState == .active ? "in front" : "not in front")")
            write()
        }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        try? session.setActive(false, options: [.notifyOthersOnDeactivation])
        let recorded = collector.take()
        note("recorded \(format(Double(recorded.count) / rate)) s")
        write()
        let mono = recorded.map { Int16(max(-32768, min(32767, ($0 * 32767).rounded()))) }
        guard let samples = try? AudioResampler.resampled(mono, from: rate, to: SpeakerDiarizationAudio.sampleRate), !samples.isEmpty else {
            note("FAILED: no audio.")
            write()
            return
        }

        // Diarize with the engines the app has.
        var engines: [(label: String, diarizer: any SpeakerDiarizing)] = [("pyannote community-1", FluidAudioDiarizer(modelsDirectory: models))]
        if let sortformer = SummaryAudioService.sortformerModel {
            engines.append(("Sortformer high context", SortformerSpeakerDiarizer(modelURL: sortformer, mode: .highContext)))
        }
        for entry in engines {
            note("")
            note("== \(entry.label) ==")
            let diarizer = entry.diarizer
            guard let turns = try? await Task.detached(priority: .userInitiated, operation: { try await diarizer.diarize(samples) }).value else {
                note("FAILED")
                continue
            }
            await diarizer.release()
            // The delay of the recording against the reference: the offset with the lowest error.
            var best = (offset: 0.0, score: DiarizationScore.score(hypothesis: turns, reference: reference))
            for step in stride(from: 0.0, through: 45.0, by: 0.25) {
                let shifted = turns.map { SpeakerTurn(speaker: $0.speaker, start: $0.start - step, end: $0.end - step) }
                let score = DiarizationScore.score(hypothesis: shifted, reference: reference)
                if score.errorRate < best.score.errorRate { best = (step, score) }
            }
            let shifted = turns.map { SpeakerTurn(speaker: $0.speaker, start: $0.start - best.offset, end: $0.end - best.offset) }
            let levels = SpeakerPresence.levels(samples: samples, sampleRate: SpeakerDiarizationAudio.sampleRate, turns: turns)
            let marked = SpeakerPresence.background(levels)
            note("voices \(SpeakerTurns.speakers(in: turns).count) of \(SpeakerTurns.speakers(in: reference).count); playback began "
                + "\(format(best.offset)) s into the recording; DER \(format(best.score.errorRate * 100)) %")
            for level in levels {
                let who = best.score.mapping[level.speaker].map { "reference speaker \($0)\(background.contains($0) ? " (background)" : "")" }
                    ?? "no reference speaker"
                note("voice \(level.speaker) [\(who)]: \(format(level.soloSeconds)) s alone, \(format(level.decibels)) dB, "
                    + "\(format(level.relativeDecibels)) dB to the loudest\(marked.contains(level.speaker) ? "  MARKED BACKGROUND" : "")")
            }
            if !background.isEmpty {
                let time = AlignmentEvaluation.backgroundTime(reference: reference, hypothesis: shifted, background: background, marked: marked)
                note("background leak \(format(time.leaked)) of \(format(time.backgroundOnly)) s, conversation lost "
                    + "\(format(time.lost)) of \(format(time.conversationOnly)) s")
            }
            write()
        }
        note("")
        note("done")
        write()
    }

    private nonisolated static func tap(into collector: Collector) -> @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void {
        { buffer, _ in collector.append(buffer) }
    }

    private static func format(_ value: Double) -> String { String(format: "%.2f", value) }
}
#endif
