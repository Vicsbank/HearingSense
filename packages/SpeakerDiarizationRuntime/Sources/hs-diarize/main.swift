import AVFAudio
import Foundation
import SpeakerDiarization
import SpeakerDiarizationRuntime

// hs-diarize: runs the app's diarizer on an audio file on the Mac and prints who spoke when.
// Forward-only inference. Usage:
//   swift run -c release hs-diarize <audio file> [--models <folder>] [--reference <turns.json>] [--step 0.2] [--threshold 0.6] [--fa 0.15] [--fb 0.8]
//   [--min-segment 0] [--max-speakers n] [--json]
// `--reference`: a JSON array of {"speaker": 1, "start": 0.0, "end": 2.5}; the diarization error
// rate against it is printed (no collar, overlapping talk scored).

@MainActor func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

var arguments = Array(CommandLine.arguments.dropFirst())
@MainActor func option(_ name: String) -> String? {
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
    let value = arguments[index + 1]
    arguments.removeSubrange(index ... index + 1)
    return value
}
let modelsPath = option("--models")
let referencePath = option("--reference")
// `--enroll <audio>`: a recording of one speaker's voice, put in front of the audio so that the
// speaker is recognized in it; `--me <reference speaker>` says who that is, for scoring.
let enrollPath = option("--enroll")
let meReference = option("--me").flatMap(Int.init)
// `--voiceprint <audio>`: a recording of one speaker's voice, NOT put in front of the audio: its
// voice embedding is compared with each diarized voice and each script line (`VoicePrint`).
let voicePrintPath = option("--voiceprint")
let scriptPath = option("--script")
let backgroundPath = option("--background")
let margin = option("--background-margin").flatMap(Double.init)
let wordShare = option("--word-share").flatMap(Double.init)
let step = option("--step").flatMap(Double.init)
let threshold = option("--threshold").flatMap(Double.init)
let maximumSpeakers = option("--max-speakers").flatMap(Int.init)
let minimumSegment = option("--min-segment").flatMap(Double.init)
let warmStartFa = option("--fa").flatMap(Double.init)
let warmStartFb = option("--fb").flatMap(Double.init)
// `--engine sortformer-offline|sortformer-high --sortformer <compiled model>`: Sortformer instead of
// the app's pipeline, for comparison.
let engine = option("--engine") ?? "pyannote"
let sortformerPath = option("--sortformer")
let asJSON = arguments.contains("--json")
arguments.removeAll { $0 == "--json" }
guard let audioPath = arguments.first else { fail("usage: hs-diarize <audio file> [--models <folder>] [--reference <turns.json>] [--step 0.2] [--threshold 0.6] [--json]") }

let repositoryModels = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("apps/ios/HearingSense/Resources/SpeakerDiarizationModels.bundle")
let models = modelsPath.map { URL(fileURLWithPath: $0) } ?? repositoryModels
guard FluidAudioDiarizer.hasModels(in: models) else { fail("Models not found in \(models.path). Run tools/prepare_diarization_models.py.") }

let file = try AVAudioFile(forReading: URL(fileURLWithPath: audioPath))
guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else { fail("Cannot read the file.") }
try file.read(into: buffer)
guard let channels = buffer.floatChannelData else { fail("Unsupported sample format.") }
let mono = (0 ..< Int(buffer.frameLength)).map { Int16(max(-32768, min(32767, (channels[0][$0] * 32767).rounded()))) }
let samples = try AudioResampler.resampled(mono, from: file.processingFormat.sampleRate, to: SpeakerDiarizationAudio.sampleRate)
let audioSeconds = Double(samples.count) / SpeakerDiarizationAudio.sampleRate

var configuration = FluidAudioDiarizer.Configuration()
if let step { configuration.stepRatio = step }
if let threshold { configuration.clusteringThreshold = threshold }
configuration.maximumSpeakers = maximumSpeakers
if let minimumSegment { configuration.minimumSegmentSeconds = minimumSegment }
if let warmStartFa { configuration.warmStartFa = warmStartFa }
if let warmStartFb { configuration.warmStartFb = warmStartFb }
let diarizer: any SpeakerDiarizing
if engine == "pyannote" {
    diarizer = FluidAudioDiarizer(modelsDirectory: models, configuration: configuration)
} else if engine == "fused" {
    // Sortformer high context decides who is who; the pyannote pipeline fills in what it missed.
    guard let sortformerPath else { fail("--engine fused needs --sortformer <compiled model>") }
    var fusion = SpeakerFusion.Policy()
    if arguments.contains("--no-new-speakers") { fusion.newSpeakerSeconds = nil }
    diarizer = FusedSpeakerDiarizer(primary: SortformerSpeakerDiarizer(modelURL: URL(fileURLWithPath: sortformerPath), mode: .highContext),
                                    secondary: FluidAudioDiarizer(modelsDirectory: models, configuration: configuration), policy: fusion)
} else {
    guard let sortformerPath, let mode = SortformerSpeakerDiarizer.Mode(rawValue: engine == "sortformer-high" ? "high-context" : "offline")
    else { fail("--engine \(engine) needs --sortformer <compiled model>") }
    diarizer = SortformerSpeakerDiarizer(modelURL: URL(fileURLWithPath: sortformerPath), mode: mode)
}
let loadBegan = Date()
try await diarizer.prepare()
let loadSeconds = Date().timeIntervalSince(loadBegan)
let began = Date()
var enrollment: [Float] = []
if let enrollPath {
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: enrollPath))
    guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else { fail("Cannot read the enrollment.") }
    try file.read(into: buffer)
    guard let channels = buffer.floatChannelData else { fail("Unsupported sample format.") }
    let mono = (0 ..< Int(buffer.frameLength)).map { Int16(max(-32768, min(32767, (channels[0][$0] * 32767).rounded()))) }
    enrollment = try AudioResampler.resampled(mono, from: file.processingFormat.sampleRate, to: SpeakerDiarizationAudio.sampleRate)
}
let enrolled = try await EnrolledVoice.diarize(samples, enrollment: enrollment, diarizer: diarizer)
let turns = enrolled.turns
let seconds = Date().timeIntervalSince(began)

var report: [String: Any] = [
    "audio_seconds": audioSeconds, "load_seconds": loadSeconds, "diarization_seconds": seconds,
    "speakers": SpeakerTurns.speakers(in: turns).count, "overlap_seconds": SpeakerTurns.overlapSeconds(turns),
    "turns": turns.map { ["speaker": $0.speaker, "start": $0.start, "end": $0.end] },
]
// Level of each voice relative to the loudest (the foreground / background cue).
let levels = SpeakerPresence.levels(samples: samples, sampleRate: SpeakerDiarizationAudio.sampleRate, turns: turns)
var presence = SpeakerPresence.Policy.standard
if let margin { presence.backgroundMargin = margin }
let background = SpeakerPresence.background(levels, policy: presence)
var levelLines: [String] = []
var referenceOf: [Int: Int] = [:]
if let referencePath {
    let reference = try JSONDecoder().decode([SpeakerTurn].self, from: Data(contentsOf: URL(fileURLWithPath: referencePath)))
    let score = DiarizationScore.score(hypothesis: turns, reference: reference)
    referenceOf = score.mapping
    report["der"] = score.errorRate
    report["missed_seconds"] = score.missed
    report["false_alarm_seconds"] = score.falseAlarm
    report["confusion_seconds"] = score.confusion
    report["reference_speech_seconds"] = score.referenceSpeech
    report["reference_overlap_seconds"] = SpeakerTurns.overlapSeconds(reference)
    report["reference_speakers"] = SpeakerTurns.speakers(in: reference).count
    // Without a script: each reference turn of a second or more stands for an utterance (real
    // recordings here have no transcript), with a "word" every 0.3 s.
    if scriptPath == nil {
        // `--background`: a JSON array of the reference speakers who are not in the conversation.
        // Their turns count only where the conversation is silent for most of the turn: under
        // the conversation's own speech nobody would hear (or transcribe) them.
        let backgroundSpeakers = Set(try backgroundPath.map { try JSONDecoder().decode([Int].self, from: Data(contentsOf: URL(fileURLWithPath: $0))) } ?? [])
        let front = reference.filter { !backgroundSpeakers.contains($0.speaker) }
        if !backgroundSpeakers.isEmpty {
            // By time: what the diarizer reports while only background speakers talk, and
            // while only the conversation talks. Voices are tagged: reference 2n, hypothesis 2n+1.
            let tagged = reference.map { SpeakerTurn(speaker: $0.speaker * 2, start: $0.start, end: $0.end) }
                + turns.map { SpeakerTurn(speaker: $0.speaker * 2 + 1, start: $0.start, end: $0.end) }
            var backOnly = 0.0, backHeardAsFront = 0.0, backHeardAsBack = 0.0, frontOnly = 0.0, frontHeardAsBack = 0.0
            for piece in SpeakerTurns.activity(tagged) {
                let length = piece.end - piece.start
                let referenceActive = piece.speakers.filter { $0 % 2 == 0 }.map { $0 / 2 }
                let voices = piece.speakers.filter { $0 % 2 == 1 }.map { $0 / 2 }
                guard !referenceActive.isEmpty else { continue }
                if referenceActive.allSatisfy(backgroundSpeakers.contains) {
                    backOnly += length
                    if voices.contains(where: { !background.contains($0) }) { backHeardAsFront += length }
                    else if !voices.isEmpty { backHeardAsBack += length }
                } else if !referenceActive.contains(where: backgroundSpeakers.contains) {
                    frontOnly += length
                    if !voices.isEmpty, voices.allSatisfy(background.contains) { frontHeardAsBack += length }
                }
            }
            report["background_time"] = ["back_only": backOnly, "back_as_front": backHeardAsFront, "back_as_back": backHeardAsBack,
                                         "front_only": frontOnly, "front_as_back": frontHeardAsBack]
        }
        let lines = reference.filter { turn in
            guard turn.end - turn.start >= 1 else { return false }
            guard backgroundSpeakers.contains(turn.speaker) else { return true }
            let covered = SpeakerTurns.activity(front.compactMap { other -> SpeakerTurn? in
                let lower = max(other.start, turn.start), upper = min(other.end, turn.end)
                return upper > lower ? SpeakerTurn(speaker: 0, start: lower, end: upper) : nil
            }).reduce(0) { $0 + $1.end - $1.start }
            return covered <= 0.3 * (turn.end - turn.start)
        }
            .map { AlignmentEvaluation.ScriptLine(speaker: $0.speaker, start: $0.start, end: $0.end, text: "") }
        let words = lines.map { line in
            stride(from: line.start, to: line.end, by: 0.3).map { (start: $0, end: min($0 + 0.3, line.end)) }
        }
        let assigned = SpeakerAligner.assign(utterances: lines.map { (start: $0.start, end: $0.end) }, words: words, turns: turns)
        let tally = AlignmentEvaluation.tally(assigned, script: lines, mapping: score.mapping)
        report["turn_tally"] = ["utterances": tally.utterances, "right": tally.right, "wrong": tally.wrong, "unassigned": tally.unassigned]
        // Per reference speaker: where its utterances went (hypothesis voice, 0 for none).
        var destinations: [String: [String: Int]] = [:]
        for (line, assignment) in zip(lines, assigned) {
            destinations[String(line.speaker), default: [:]][String(assignment.speaker ?? 0), default: 0] += 1
        }
        report["turn_destinations"] = destinations
        // The enrolled speaker: of their utterances, how many are recognized as theirs; and how
        // many of the others' are taken for theirs.
        if let meReference {
            var mine = 0, mineAsMe = 0, mineAsOther = 0, others = 0, othersAsMe = 0
            for (line, assignment) in zip(lines, assigned) {
                let isMe = assignment.speaker != nil && assignment.speaker == enrolled.listener
                if line.speaker == meReference {
                    mine += 1
                    if isMe { mineAsMe += 1 } else if assignment.speaker != nil { mineAsOther += 1 }
                } else {
                    others += 1
                    if isMe { othersAsMe += 1 }
                }
            }
            report["me"] = ["found": enrolled.listener != nil, "mine": mine, "mine_as_me": mineAsMe, "mine_as_other": mineAsOther,
                            "others": others, "others_as_me": othersAsMe]
        }
    }
    // `--script`: a JSON array of {"speaker", "start", "end", "text"}; how many of its lines the
    // alignment gives to the right speaker, judged as whole lines and word by word.
    if let scriptPath {
        struct Line: Decodable { var speaker: Int; var start: Double; var end: Double; var text: String? }
        let script = try JSONDecoder().decode([Line].self, from: Data(contentsOf: URL(fileURLWithPath: scriptPath)))
            .map { AlignmentEvaluation.ScriptLine(speaker: $0.speaker, start: $0.start, end: $0.end, text: $0.text ?? "") }
        var policy = SpeakerAlignmentPolicy.standard
        if let wordShare { policy.minimumWordShare = wordShare }
        let spans = script.map { (start: $0.start, end: $0.end) }
        let bySentence = SpeakerAligner.assign(utterances: spans, turns: turns, policy: policy)
        let byWord = SpeakerAligner.assign(utterances: spans, words: script.map(AlignmentEvaluation.spreadWords), turns: turns, policy: policy)
        report["by_sentence"] = AlignmentEvaluation.tally(bySentence, script: script, mapping: score.mapping).text
        report["by_word"] = AlignmentEvaluation.tally(byWord, script: script, mapping: score.mapping).text
        // Lines joined where the next person takes over within `--join-gap` seconds (the
        // recognizer does not end an utterance there): words right / wrong / without a speaker.
        let joinGap = option("--join-gap").flatMap(Double.init) ?? 0.6
        let joinedLines = AlignmentEvaluation.joined(script, maximumGap: joinGap)
        // `--front-only`: the turns of background voices (by level) are left out before the words
        // are given to speakers, as the app does.
        let aligned = arguments.contains("--front-only") ? turns.filter { !background.contains($0.speaker) } : turns
        report["background_voices"] = background.count
        let whole = AlignmentEvaluation.wordTally(joinedLines, turns: aligned, mapping: score.mapping, cut: false, policy: policy)
        let cut = AlignmentEvaluation.wordTally(joinedLines, turns: aligned, mapping: score.mapping, cut: true, policy: policy)
        report["joined"] = ["utterances": joinedLines.count, "with_change": joinedLines.count(where: \.hasChange),
                            "whole": [whole.right, whole.wrong, whole.none], "cut": [cut.right, cut.wrong, cut.none]]
    }
}
for level in levels {
    let seconds = turns.filter { $0.speaker == level.speaker }.reduce(0) { $0 + $1.end - $1.start }
    levelLines.append(String(format: "voice %d%@: %.1f s (%.1f s alone), %.1f dB, %+.1f dB to the loudest%@", level.speaker,
                             referenceOf[level.speaker].map { " (reference speaker \($0))" } ?? "", seconds, level.soloSeconds,
                             level.decibels, level.relativeDecibels, background.contains(level.speaker) ? "  BACKGROUND" : ""))
}
if let voicePrintPath {
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: voicePrintPath))
    guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else { fail("Cannot read the voice print recording.") }
    try file.read(into: buffer)
    guard let channels = buffer.floatChannelData else { fail("Unsupported sample format.") }
    let mono = (0 ..< Int(buffer.frameLength)).map { Int16(max(-32768, min(32767, (channels[0][$0] * 32767).rounded()))) }
    let own = try AudioResampler.resampled(mono, from: file.processingFormat.sampleRate, to: SpeakerDiarizationAudio.sampleRate)
    let embedder = FluidAudioDiarizer(modelsDirectory: models, configuration: configuration)
    let began = Date()
    guard let print = try await embedder.embeddings(own, spans: [(0, Double(own.count) / SpeakerDiarizationAudio.sampleRate)]).first, !print.isEmpty
    else { fail("No embedding of the voice print recording.") }
    // Each diarized voice: the embeddings of the stretches where it talks alone, averaged by length.
    var voiceSimilarity: [String: Double] = [:]
    for (voice, spans) in VoicePrint.soloSpans(of: turns) {
        let vectors = try await embedder.embeddings(samples, spans: spans)
        voiceSimilarity[String(voice)] = VoicePrint.similarity(print, VoicePrint.mean(vectors, weights: spans.map { $0.end - $0.start }))
    }
    report["voiceprint_voices"] = voiceSimilarity
    // Each script line on its own (what "is this sentence mine?" would be asked of).
    if let scriptPath {
        struct Line: Decodable { var start: Double; var end: Double }
        let lines = try JSONDecoder().decode([Line].self, from: Data(contentsOf: URL(fileURLWithPath: scriptPath)))
        let vectors = try await embedder.embeddings(samples, spans: lines.map { ($0.start, $0.end) })
        report["voiceprint_lines"] = vectors.map { VoicePrint.similarity(print, $0) }
    }
    report["voiceprint_seconds"] = Date().timeIntervalSince(began)
}
report["levels"] = levelLines
// The listener's voice among the turns (`--enroll`); 0: not found or no enrollment.
report["listener"] = enrolled.listener ?? 0
report["voices"] = levels.map { level -> [String: Any] in
    ["voice": level.speaker, "reference": referenceOf[level.speaker] ?? 0, "solo_seconds": level.soloSeconds,
     "seconds": turns.filter { $0.speaker == level.speaker }.reduce(0) { $0 + $1.end - $1.start },
     "relative_db": level.relativeDecibels, "background": background.contains(level.speaker)]
}
if asJSON {
    print(String(decoding: try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]), as: UTF8.self))
} else {
    for turn in turns { print(String(format: "%7.2f – %7.2f  Speaker %d", turn.start, turn.end, turn.speaker)) }
    print(String(format: "audio %.1f s, load %.2f s, diarization %.2f s (%.0fx real time), %d speaker(s), %.1f s overlapping",
                 audioSeconds, loadSeconds, seconds, audioSeconds / max(seconds, 0.001), SpeakerTurns.speakers(in: turns).count,
                 SpeakerTurns.overlapSeconds(turns)))
    if let der = report["der"] as? Double {
        print(String(format: "DER %.1f%% (missed %.1f s, false alarm %.1f s, confusion %.1f s of %.1f s reference speech)", der * 100,
                     report["missed_seconds"] as! Double, report["false_alarm_seconds"] as! Double, report["confusion_seconds"] as! Double,
                     report["reference_speech_seconds"] as! Double))
    }
    for line in levelLines { print(line) }
    for key in ["by_sentence", "by_word"] { if let text = report[key] as? String { print("\(key): \(text)") } }
}
