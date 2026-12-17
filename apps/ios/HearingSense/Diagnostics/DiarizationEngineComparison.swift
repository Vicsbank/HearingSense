#if DEBUG
import AVFAudio
import Foundation
import HearingSenseAudio
import SpeakerDiarization
import SpeakerDiarizationRuntime
import UIKit

/// `--hs-diarization-selftest --hs-diarization-engines` (Debug builds): the app's diarizer and
/// Sortformer on the same recordings on this device, microphone off, writing
/// `Documents/hearing-sense-diarization-engines.txt`.
///
/// Input, copied into the app's Documents beforehand (nothing of it is in the app):
/// `diarization-test-v2/<name>.wav` with `<name>.turns.json` and optionally
/// `<name>.background.json` (tools/diarization_test/prepare_ami_farfield.py), and
/// `diarization-models/SortformerNvidiaHigh_v2.1.mlmodelc`.
///
/// The recordings are not transcribed: every reference turn of a second or more stands for an
/// utterance. The report holds counts, timings, memory and error rates only.
enum DiarizationEngineComparison {
    static let argument = "--hs-diarization-engines"
    static let fileName = "hearing-sense-diarization-engines.txt"
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains(argument) }

    private struct Totals {
        var right = 0, wrong = 0, unassigned = 0
        var error = 0.0, speech = 0.0, seconds = 0.0, audio = 0.0
        var leaked = 0.0, backgroundOnly = 0.0, lost = 0.0, conversationOnly = 0.0
        var files = 0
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

        note("Hearing Sense diarization engines · \(Date.now.formatted(.iso8601)) · \(DeviceInfo.summary)")
        note("Microphone: off. Audio: test files. No transcription; reference turns of 1 s or more stand for utterances.")
        guard !DeviceTestMode.configuration.prohibitsModelInference else {
            note("NOT RUN: model inference is prohibited by the device test mode.")
            write()
            return
        }
        let folder = documents.appendingPathComponent("diarization-test-v2", isDirectory: true)
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasSuffix(".wav") }.map { String($0.dropLast(4)) }.sorted()
        guard !names.isEmpty else {
            note("NOT RUN: no .wav files in Documents/diarization-test-v2.")
            write()
            return
        }
        var engines: [(label: String, diarizer: any SpeakerDiarizing)] = []
        if let models = SummaryAudioService.bundledModelsDirectory {
            engines.append(("pyannote community-1 (the app's)", FluidAudioDiarizer(modelsDirectory: models)))
        }
        let sortformer = documents.appendingPathComponent("diarization-models/SortformerNvidiaHigh_v2.1.mlmodelc")
        if FileManager.default.fileExists(atPath: sortformer.path) {
            engines.append(("Sortformer high context, palettized", SortformerSpeakerDiarizer(modelURL: sortformer, mode: .highContext)))
            if let models = SummaryAudioService.bundledModelsDirectory {
                engines.append(("Fused: Sortformer + pyannote (the app's with the model present)",
                                FusedSpeakerDiarizer(primary: SortformerSpeakerDiarizer(modelURL: sortformer, mode: .highContext),
                                                     secondary: FluidAudioDiarizer(modelsDirectory: models))))
            }
        }
        note("Memory at the start: \(megabytes()) MB")
        write()

        for engine in engines {
            note("")
            note("== \(engine.label) ==")
            let before = megabytes()
            let loadBegan = Date()
            do {
                try await engine.diarizer.prepare()
            } catch {
                note("FAILED: the model could not be loaded (\(type(of: error))).")
                write()
                continue
            }
            note("model loaded in \(format(Date().timeIntervalSince(loadBegan))) s; memory \(before) MB -> \(megabytes()) MB")
            write()
            var totals = Totals()
            var peak = megabytes()
            let decoder = JSONDecoder()
            for name in names {
                guard let reference = (try? Data(contentsOf: folder.appendingPathComponent(name + ".turns.json")))
                    .flatMap({ try? decoder.decode([SpeakerTurn].self, from: $0) }),
                    let samples = read(folder.appendingPathComponent(name + ".wav"))
                else { note("\(name): skipped (unreadable)"); continue }
                let background = Set((try? Data(contentsOf: folder.appendingPathComponent(name + ".background.json")))
                    .flatMap { try? decoder.decode([Int].self, from: $0) } ?? [])
                let began = Date()
                let turns: [SpeakerTurn]
                do {
                    let diarizer = engine.diarizer
                    turns = try await Task.detached(priority: .userInitiated) { try await diarizer.diarize(samples) }.value
                } catch {
                    note("\(name): FAILED (\(type(of: error)))")
                    write()
                    continue
                }
                let seconds = Date().timeIntervalSince(began)
                peak = max(peak, megabytes())
                let audio = Double(samples.count) / SpeakerDiarizationAudio.sampleRate
                let score = DiarizationScore.score(hypothesis: turns, reference: reference)
                let script = AlignmentEvaluation.turnLines(reference: reference, background: background)
                let assigned = SpeakerAligner.assign(utterances: script.map { (start: $0.start, end: $0.end) },
                                                     words: script.map { AlignmentEvaluation.evenWords(of: $0) }, turns: turns)
                let tally = AlignmentEvaluation.tally(assigned, script: script, mapping: score.mapping)
                var line = "\(name): \(format(seconds)) s for \(format(audio)) s; voices \(SpeakerTurns.speakers(in: turns).count) of "
                    + "\(SpeakerTurns.speakers(in: reference).count); DER \(format(score.errorRate * 100)) %; "
                    + "right \(tally.right), wrong \(tally.wrong), none \(tally.unassigned)"
                if !background.isEmpty {
                    let levels = SpeakerPresence.levels(samples: samples, sampleRate: SpeakerDiarizationAudio.sampleRate, turns: turns)
                    let time = AlignmentEvaluation.backgroundTime(reference: reference, hypothesis: turns, background: background,
                                                                  marked: SpeakerPresence.background(levels))
                    line += "; background leak \(format(time.leaked)) of \(format(time.backgroundOnly)) s, "
                        + "conversation lost \(format(time.lost)) of \(format(time.conversationOnly)) s"
                    totals.leaked += time.leaked
                    totals.backgroundOnly += time.backgroundOnly
                    totals.lost += time.lost
                    totals.conversationOnly += time.conversationOnly
                } else {
                    // Totals of the alignment are over the recordings without a mixed-in background.
                    totals.right += tally.right
                    totals.wrong += tally.wrong
                    totals.unassigned += tally.unassigned
                    totals.error += score.errorRate * score.referenceSpeech
                    totals.speech += score.referenceSpeech
                }
                totals.seconds += seconds
                totals.audio += audio
                totals.files += 1
                note(line)
                write()
            }
            note("TOTAL \(totals.files) recordings: \(format(totals.seconds)) s for \(format(totals.audio)) s of audio "
                + "(\(format(totals.seconds / max(Double(totals.files), 1))) s each); without background: DER "
                + "\(format(totals.speech > 0 ? totals.error / totals.speech * 100 : 0)) %, right \(totals.right), wrong \(totals.wrong), "
                + "none \(totals.unassigned); with background: leak \(format(totals.leaked)) of \(format(totals.backgroundOnly)) s, "
                + "lost \(format(totals.lost)) of \(format(totals.conversationOnly)) s; peak memory \(peak) MB")
            await engine.diarizer.release()
            var readings = ["at once \(megabytes()) MB"]
            for wait in [3, 7] {
                try? await Task.sleep(for: .seconds(wait))
                readings.append("after \(wait == 3 ? 3 : 10) s \(megabytes()) MB")
            }
            note("memory after release: " + readings.joined(separator: ", "))
            // A second load in the same launch (what a summary after a release has to wait for).
            let again = Date()
            if (try? await engine.diarizer.prepare()) != nil {
                note("loaded again in \(format(Date().timeIntervalSince(again))) s; memory \(megabytes()) MB")
                await engine.diarizer.release()
                try? await Task.sleep(for: .seconds(3))
                note("memory after the second release (3 s): \(megabytes()) MB")
            }
            write()
        }
        note("")
        note("done")
        write()
    }

    /// 16 kHz mono samples of a PCM file.
    private static func read(_ url: URL) -> [Float]? {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0,
              let whole = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: whole)) != nil, let channel = whole.floatChannelData?[0]
        else { return nil }
        let frames = Int(whole.frameLength)
        let mono = (0 ..< frames).map { Int16(max(-32768, min(32767, (channel[$0] * 32767).rounded()))) }
        return try? AudioResampler.resampled(mono, from: file.processingFormat.sampleRate, to: SpeakerDiarizationAudio.sampleRate)
    }

    /// The app's memory footprint as iOS counts it.
    private static func megabytes() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : -1
    }

    private static func format(_ value: Double) -> String { String(format: "%.2f", value) }
}
#endif
