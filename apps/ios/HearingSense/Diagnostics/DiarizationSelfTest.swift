#if DEBUG
import AVFAudio
import ConversationUnderstanding
import Foundation
import HearingSenseAudio
import SpeakerDiarization
import SpeakerDiarizationRuntime
import SummaryPostprocessing
import UIKit

/// `--hs-diarization-selftest` (Debug builds): the speaker-diarization path on this device,
/// microphone off, writing `Documents/hearing-sense-diarization-selftest.txt`.
///
/// Input: test recordings copied into `Documents/diarization-test/` beforehand (they are not in
/// the app): `<name>.wav` (or `.m4a`, up to about five minutes) with `<name>.turns.json` (who really
/// spoke when) and, for the synthetic dialogues only, `<name>.script.json` (the invented sentences
/// with their times, standing in for the speech recognizer). See tools/diarization_test/. A
/// recording without `.turns.json` (the student's own, named `<name>_<n>spk` for n people) is
/// diarized only: voices found against n, and how long each talks. It is not transcribed.
///
/// Real: the audio ring buffer, the resampling, FluidAudio's offline diarizer with the bundled
/// Core ML models, the alignment, the summary engines (Qwen when installed, else Apple's model),
/// the postprocessing with the evidence-based attribution, and the AAC archive (in a temporary
/// folder). Synthetic: the microphone (off; the file is fed into the buffer) and the transcript.
///
/// The report holds counts, timings and error rates only: no audio and no sentence.
/// Needs model inference to be allowed: `--hs-test-mode locked --hs-test-allow model`.
@MainActor
enum DiarizationSelfTest {
    static let argument = "--hs-diarization-selftest"
    static let fileName = "hearing-sense-diarization-selftest.txt"
    static let folderName = "diarization-test"
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains(argument) }

    private struct Line: Decodable {
        var speaker: Int
        var start: TimeInterval
        var end: TimeInterval
        var text: String?
    }

    static func run() async {
        if DiarizationMicTest.isRequested { await DiarizationMicTest.run(); return }
        if DiarizationEngineComparison.isRequested {
            await DiarizationEngineComparison.run()
            return
        }
        var lines: [String] = []
        func note(_ line: String) { lines.append(line) }
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let output = documents.appendingPathComponent(fileName)
        func write() { try? lines.joined(separator: "\n").appending("\n").write(to: output, atomically: true, encoding: .utf8) }
        let idleTimerWasDisabled = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = idleTimerWasDisabled }

        note("Hearing Sense diarization self-test · \(Date.now.formatted(.iso8601)) · \(DeviceInfo.summary)")
        note("Microphone: off. Audio: test files fed into the buffer. Transcript: synthetic script (where there is one).")
        guard !DeviceTestMode.configuration.prohibitsModelInference else {
            note("NOT RUN: model inference is prohibited by the device test mode (use --hs-test-mode locked --hs-test-allow model).")
            write()
            return
        }
        guard let models = SummaryAudioService.bundledModelsDirectory else {
            note("NOT RUN: the diarization models are not in the app bundle.")
            write()
            return
        }
        let folder = documents.appendingPathComponent(folderName, isDirectory: true)
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasSuffix(".wav") || $0.hasSuffix(".m4a") }.sorted()
        guard !names.isEmpty else {
            note("NOT RUN: no .wav or .m4a files in Documents/\(folderName).")
            write()
            return
        }
        write()

        // The engine the app would use: Sortformer where its model is present, else pyannote.
        let diarizer: any SpeakerDiarizing
        if let sortformer = SummaryAudioService.sortformerModel {
            diarizer = FusedSpeakerDiarizer(primary: SortformerSpeakerDiarizer(modelURL: sortformer, mode: .highContext),
                                            secondary: FluidAudioDiarizer(modelsDirectory: models))
            note("Engine: Sortformer high context (palettized) + pyannote community-1, fused")
        } else {
            diarizer = FluidAudioDiarizer(modelsDirectory: models)
            note("Engine: pyannote community-1")
        }
        let loadBegan = Date()
        do {
            try await diarizer.prepare()
        } catch {
            note("FAILED: the models could not be loaded (\(type(of: error))).")
            write()
            return
        }
        note("Models loaded in \(format(Date().timeIntervalSince(loadBegan))) s (first load after launch).")

        let coordinator = SummarizationSetup.makeCoordinator()
        var recapPolicy = ConversationRecapEngine.Policy()
        let routing = SummarizationSetup.routingPolicy
        recapPolicy.timeout = routing.primaryTimeout + routing.fallbackTimeout + 1
        recapPolicy.rewriteTimeout = recapPolicy.timeout
        let bufferPolicy = ConversationBufferPolicy(lookBack: 240, maximumUtterances: 120, maximumCharacters: 12000)
        let engine = ConversationRecapEngine(summarizer: coordinator, policy: recapPolicy, bufferPolicy: bufferPolicy)
        note("Some summary engine available: \(await coordinator.isAvailable())")
        let archiveFolder = FileManager.default.temporaryDirectory.appendingPathComponent("diarization-selftest-audio", isDirectory: true)
        try? FileManager.default.removeItem(at: archiveFolder)
        let archive = SummaryAudioArchive(directory: archiveFolder)
        defer { try? FileManager.default.removeItem(at: archiveFolder) }

        for fileName in names {
            let name = String(fileName.dropLast(4))
            note("")
            note("== \(name) ==")
            let decoder = JSONDecoder()
            // A recording without reference turns (the student's own): only what was found.
            let reference = (try? Data(contentsOf: folder.appendingPathComponent(name + ".turns.json")))
                .flatMap { try? decoder.decode([Line].self, from: $0) } ?? []
            let script = ((try? Data(contentsOf: folder.appendingPathComponent(name + ".script.json")))
                .flatMap { try? decoder.decode([Line].self, from: $0) } ?? [])
                .map { AlignmentEvaluation.ScriptLine(speaker: $0.speaker, start: $0.start, end: $0.end, text: $0.text ?? "") }

            // 1. The file goes through the audio buffer as microphone audio would, with the
            //    clock set so that it ended just now.
            let buffer = ConversationAudioBuffer(capacitySeconds: 330)
            buffer.setEnabled(true)
            guard let fed = feed(folder.appendingPathComponent(fileName), into: buffer) else { note("skipped: unreadable audio"); continue }
            let origin = fed.origin
            let whole = Date()
            guard let clip = buffer.clip(from: origin, to: origin.addingTimeInterval(fed.seconds)) else { note("skipped: no clip"); continue }

            // 2. Diarization and alignment (the models are already loaded). The script has the
            //    times of whole lines only, so word times are spread over each line.
            let spans = script.map { (start: origin.addingTimeInterval($0.start), end: origin.addingTimeInterval($0.end)) }
            let words = script.map { line in
                AlignmentEvaluation.spreadWords(of: line).map {
                    DateInterval(start: origin.addingTimeInterval($0.start), end: origin.addingTimeInterval($0.end))
                }
            }
            let labels: SpeakerLabels
            do {
                labels = try await Task.detached(priority: .userInitiated) {
                    try await SpeakerLabeler.label(utterances: spans, words: words, clip: clip, diarizer: diarizer)
                }.value
            } catch {
                note("FAILED: diarization (\(type(of: error)))")
                continue
            }
            let offset = clip.start.timeIntervalSinceReferenceDate
            let hypothesis = labels.turns.map { SpeakerTurn(speaker: $0.speaker, start: $0.start - offset, end: $0.end - offset) }
            note("audio \(format(clip.duration)) s at \(Int(clip.sampleRate)) Hz; diarization + alignment \(format(labels.processingSeconds)) s"
                + " (\(format(clip.duration / max(labels.processingSeconds, 0.001)))× real time)")
            guard !reference.isEmpty else {
                // "<name>_<n>spk.wav" says how many people talk in it.
                let expected = name.split(separator: "_").last.flatMap { $0.hasSuffix("spk") ? Int($0.dropLast(3)) : nil }
                note("speakers found \(labels.speakerCount)\(expected.map { " (the file name says \($0))" } ?? ""); "
                    + "\(format(SpeakerTurns.overlapSeconds(hypothesis))) s of talking at the same time heard")
                for speaker in SpeakerTurns.speakers(in: hypothesis).sorted() {
                    let own = hypothesis.filter { $0.speaker == speaker }
                    note("  Speaker \(speaker): \(format(own.reduce(0) { $0 + $1.end - $1.start })) s in \(own.count) turn(s), "
                        + "first heard at \(format(own.map(\.start).min() ?? 0)) s")
                }
                write()
                continue
            }
            let truth = reference.map { SpeakerTurn(speaker: $0.speaker, start: $0.start, end: $0.end) }
            let score = DiarizationScore.score(hypothesis: hypothesis, reference: truth)
            note("speakers found \(labels.speakerCount) of \(Set(truth.map(\.speaker)).count); reference overlap "
                + "\(format(SpeakerTurns.overlapSeconds(truth))) s of \(format(score.referenceSpeech)) s speech")
            note("DER \(format(score.errorRate * 100)) % (missed \(format(score.missed)) s, false alarm \(format(score.falseAlarm)) s, "
                + "confusion \(format(score.confusion)) s; no collar, overlap scored)")
            write()
            guard !script.isEmpty else { continue }

            // 3. Utterances: how many got a speaker, and how many of those the right one; judged
            //    as whole lines (the earlier rule) and word by word (what the app does when the
            //    recognizer reports word times).
            let bySentence = SpeakerAligner.assign(utterances: script.map { (start: $0.start, end: $0.end) }, turns: hypothesis)
            note("by sentence: " + AlignmentEvaluation.tally(bySentence, script: script, mapping: score.mapping).text)
            note("by word:     " + AlignmentEvaluation.tally(labels.assignments, script: script, mapping: score.mapping).text)
            note("background voices: \(labels.backgroundSpeakers.count); utterances left out of the summary: \(labels.isBackground.count(where: { $0 }))")

            // 4. The summary, with the real engines and checks.
            var rolling = RollingConversationBuffer(policy: bufferPolicy)
            rolling.begin(at: origin)
            for line in script {
                let end = origin.addingTimeInterval(line.end)
                rolling.append(BufferedUtterance(text: line.text, start: origin.addingTimeInterval(line.start), end: end), now: end)
            }
            let excerpt = rolling.excerpt(now: origin.addingTimeInterval(fed.seconds))
            guard excerpt.utterances.count == script.count else {
                note("FAILED: the excerpt holds \(excerpt.utterances.count) of \(script.count) utterances")
                continue
            }
            let recapBegan = Date()
            let recap = await engine.recap(excerpt.labelled(speakers: labels.speakers, pieces: labels.excerptPieces, background: labels.backgroundSpeakers))
            let recapSeconds = Date().timeIntervalSince(recapBegan)
            let statements = recap.summary.split(whereSeparator: { ".!?".contains($0) }).count + recap.keyPoints.count
            note("summary: \(recap.isSummary ? "written" : "none (\(recap.source.rawValue))") by \(recap.engineLabel ?? "no engine")"
                + "\(recap.fallbackReason.map { " (fallback: \($0))" } ?? "") in \(format(recapSeconds)) s; "
                + "\(statements) statement(s), \(recap.speakerStatements.count) with a speaker "
                + "(\(recap.speakerStatements.count(where: { $0.speakers.count == 1 })) one voice, "
                + "\(recap.speakerStatements.count(where: { $0.speakers.count > 1 })) two voices)")
            if !recap.corrections.isEmpty { note("  checks:" + ConversationIntelligenceController.tally(recap.corrections)) }
            for attempt in await coordinator.lastAttempts {
                note("  engine attempt: \(attempt.engine.label), \(format(attempt.seconds)) s, \(attempt.failure ?? "success")")
            }

            // 5. The recording, stored as the app stores it.
            let storeBegan = Date()
            let id = UUID()
            let stored = try? archive.append(clip, turns: labels.turns, to: id)
            note("recording stored: \(stored != nil ? "yes" : "no"), \(archive.totalBytes / 1024) KB in \(format(Date().timeIntervalSince(storeBegan))) s")
            try? archive.delete(id)
            note("TOTAL from the request to the saved summary: \(format(Date().timeIntervalSince(whole))) s")
            write()
        }
        await diarizer.release()
        await coordinator.releaseResources()
        note("")
        note("done")
        write()
    }

    /// Reads a PCM file and appends it to `buffer` in tap-sized pieces, time-stamped so that the
    /// last piece arrived now. Returns the wall-clock time of the first sample and the length.
    private static func feed(_ url: URL, into buffer: ConversationAudioBuffer) -> (origin: Date, seconds: TimeInterval)? {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0,
              let whole = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: whole)) != nil, let channel = whole.floatChannelData?[0]
        else { return nil }
        let rate = file.processingFormat.sampleRate
        let frames = Int(whole.frameLength)
        let seconds = Double(frames) / rate
        let origin = Date().addingTimeInterval(-seconds)
        var position = 0
        while position < frames {
            let count = min(4096, frames - position)
            buffer.append(UnsafeBufferPointer(start: channel + position, count: count), sampleRate: rate,
                          capturedAt: origin.addingTimeInterval(Double(position + count) / rate))
            position += count
        }
        return (origin, seconds)
    }

    private static func format(_ value: Double) -> String { String(format: "%.2f", value) }
}
#endif
