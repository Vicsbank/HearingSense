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
/// the app): `<name>.wav` with `<name>.turns.json` (who really spoke when) and, for the synthetic
/// dialogues only, `<name>.script.json` (the invented sentences with their times, standing in for
/// the speech recognizer). See tools/diarization_test/.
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
            .filter { $0.hasSuffix(".wav") }.map { String($0.dropLast(4)) }.sorted()
        guard !names.isEmpty else {
            note("NOT RUN: no .wav files in Documents/\(folderName).")
            write()
            return
        }
        write()

        let diarizer = FluidAudioDiarizer(modelsDirectory: models)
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

        for name in names {
            note("")
            note("== \(name) ==")
            let decoder = JSONDecoder()
            guard let reference = (try? Data(contentsOf: folder.appendingPathComponent(name + ".turns.json")))
                .flatMap({ try? decoder.decode([Line].self, from: $0) })
            else { note("skipped: no reference turns"); continue }
            let script = (try? Data(contentsOf: folder.appendingPathComponent(name + ".script.json")))
                .flatMap { try? decoder.decode([Line].self, from: $0) } ?? []

            // 1. The file goes through the audio buffer as microphone audio would, with the
            //    clock set so that it ended just now.
            let buffer = ConversationAudioBuffer(capacitySeconds: 240)
            buffer.setEnabled(true)
            guard let fed = feed(folder.appendingPathComponent(name + ".wav"), into: buffer) else { note("skipped: unreadable audio"); continue }
            let origin = fed.origin
            let whole = Date()
            guard let clip = buffer.clip(from: origin, to: origin.addingTimeInterval(fed.seconds)) else { note("skipped: no clip"); continue }

            // 2. Diarization and alignment (the models are already loaded).
            let spans = (script.isEmpty ? reference : script).map {
                (start: origin.addingTimeInterval($0.start), end: origin.addingTimeInterval($0.end))
            }
            let labels: SpeakerLabels
            do {
                labels = try await Task.detached(priority: .userInitiated) {
                    try await SpeakerLabeler.label(utterances: spans, clip: clip, diarizer: diarizer)
                }.value
            } catch {
                note("FAILED: diarization (\(type(of: error)))")
                continue
            }
            let offset = clip.start.timeIntervalSinceReferenceDate
            let hypothesis = labels.turns.map { SpeakerTurn(speaker: $0.speaker, start: $0.start - offset, end: $0.end - offset) }
            let truth = reference.map { SpeakerTurn(speaker: $0.speaker, start: $0.start, end: $0.end) }
            let score = DiarizationScore.score(hypothesis: hypothesis, reference: truth)
            note("audio \(format(clip.duration)) s at \(Int(clip.sampleRate)) Hz; diarization + alignment \(format(labels.processingSeconds)) s"
                + " (\(format(clip.duration / max(labels.processingSeconds, 0.001)))× real time)")
            note("speakers found \(labels.speakerCount) of \(Set(truth.map(\.speaker)).count); reference overlap "
                + "\(format(SpeakerTurns.overlapSeconds(truth))) s of \(format(score.referenceSpeech)) s speech")
            note("DER \(format(score.errorRate * 100)) % (missed \(format(score.missed)) s, false alarm \(format(score.falseAlarm)) s, "
                + "confusion \(format(score.confusion)) s; no collar, overlap scored)")
            write()
            guard !script.isEmpty else { continue }

            // 3. Utterances: how many got a speaker, and how many of those the right one.
            var right = 0, wrong = 0, mixed = 0, silent = 0
            var overlappedTotal = 0, overlappedRight = 0, overlappedWrong = 0
            for (index, assignment) in labels.assignments.enumerated() {
                let line = script[index]
                let isOverlapped = script.enumerated().contains { $0.offset != index && $0.element.start < line.end && line.start < $0.element.end }
                if isOverlapped { overlappedTotal += 1 }
                switch assignment.outcome {
                case .assigned:
                    let isRight = assignment.speaker.flatMap { score.mapping[$0] } == line.speaker
                    if isRight { right += 1 } else { wrong += 1 }
                    if isOverlapped { if isRight { overlappedRight += 1 } else { overlappedWrong += 1 } }
                case .mixedSpeakers: mixed += 1
                case .noSpeakerHeard: silent += 1
                }
            }
            note("utterances \(script.count): right speaker \(right), wrong speaker \(wrong), left without a speaker \(mixed + silent)"
                + " (\(mixed) mixed, \(silent) no voice)")
            note("utterances that overlap another \(overlappedTotal): right \(overlappedRight), wrong \(overlappedWrong), "
                + "left without a speaker \(overlappedTotal - overlappedRight - overlappedWrong)")

            // 4. The summary, with the real engines and checks.
            var rolling = RollingConversationBuffer(policy: bufferPolicy)
            rolling.begin(at: origin)
            for line in script {
                let end = origin.addingTimeInterval(line.end)
                rolling.append(BufferedUtterance(text: line.text ?? "", start: origin.addingTimeInterval(line.start), end: end), now: end)
            }
            let excerpt = rolling.excerpt(now: origin.addingTimeInterval(fed.seconds))
            guard excerpt.utterances.count == script.count else {
                note("FAILED: the excerpt holds \(excerpt.utterances.count) of \(script.count) utterances")
                continue
            }
            let recapBegan = Date()
            let recap = await engine.recap(excerpt.labelled(speakers: labels.speakers))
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
