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
let scriptPath = option("--script")
let wordShare = option("--word-share").flatMap(Double.init)
let step = option("--step").flatMap(Double.init)
let threshold = option("--threshold").flatMap(Double.init)
let maximumSpeakers = option("--max-speakers").flatMap(Int.init)
let minimumSegment = option("--min-segment").flatMap(Double.init)
let warmStartFa = option("--fa").flatMap(Double.init)
let warmStartFb = option("--fb").flatMap(Double.init)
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
let diarizer = FluidAudioDiarizer(modelsDirectory: models, configuration: configuration)
let loadBegan = Date()
try await diarizer.prepare()
let loadSeconds = Date().timeIntervalSince(loadBegan)
let began = Date()
let turns = try await diarizer.diarize(samples)
let seconds = Date().timeIntervalSince(began)

var report: [String: Any] = [
    "audio_seconds": audioSeconds, "load_seconds": loadSeconds, "diarization_seconds": seconds,
    "speakers": SpeakerTurns.speakers(in: turns).count, "overlap_seconds": SpeakerTurns.overlapSeconds(turns),
    "turns": turns.map { ["speaker": $0.speaker, "start": $0.start, "end": $0.end] },
]
// Level of each voice relative to the loudest (the foreground / background cue).
let levels = SpeakerPresence.levels(samples: samples, sampleRate: SpeakerDiarizationAudio.sampleRate, turns: turns)
let background = SpeakerPresence.background(levels)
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
    }
}
for level in levels {
    let seconds = turns.filter { $0.speaker == level.speaker }.reduce(0) { $0 + $1.end - $1.start }
    levelLines.append(String(format: "voice %d%@: %.1f s (%.1f s alone), %.1f dB, %+.1f dB to the loudest%@", level.speaker,
                             referenceOf[level.speaker].map { " (reference speaker \($0))" } ?? "", seconds, level.soloSeconds,
                             level.decibels, level.relativeDecibels, background.contains(level.speaker) ? "  BACKGROUND" : ""))
}
report["levels"] = levelLines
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
