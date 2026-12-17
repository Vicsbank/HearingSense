// Makes a clean or close-microphone recording sound like a phone on a table in a room, for the
// diarization tests: reverberation, room noise, and a phone microphone's automatic gain.
// Synthetic processing only; nothing is recorded.
//
//   swift tools/diarization_test/simulate_room.swift <in.wav> <out.wav> [--rt60 0.5] [--direct 0.35]
//         [--noise-db 20] [--babble <wav>] [--babble-db 15] [--agc] [--seed 1]
//
//   --rt60       reverberation time in seconds (0: none). The impulse response is the direct sound
//                followed by exponentially decaying noise; --direct is the share of energy in the
//                direct sound (smaller: further from the microphone).
//   --noise-db   steady room noise (low-pass filtered noise) this many dB below the speech level.
//   --babble     another recording mixed in --babble-db below the speech (people elsewhere).
//   --agc        slow automatic gain as a phone applies it: quiet passages are raised (up to 12 dB).
import Accelerate
import AVFoundation
import Foundation

var arguments = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> String? {
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
    let value = arguments[index + 1]
    arguments.removeSubrange(index ... index + 1)
    return value
}
func flag(_ name: String) -> Bool {
    guard let index = arguments.firstIndex(of: name) else { return false }
    arguments.remove(at: index)
    return true
}
let rt60 = option("--rt60").flatMap(Double.init) ?? 0
let direct = option("--direct").flatMap(Double.init) ?? 0.35
let noiseDB = option("--noise-db").flatMap(Double.init)
let babblePath = option("--babble")
let babbleDB = option("--babble-db").flatMap(Double.init) ?? 15
let agc = flag("--agc")
var seed = UInt64(option("--seed").flatMap(Int.init) ?? 1)
guard arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: simulate_room.swift <in.wav> <out.wav> [options]\n".utf8))
    exit(2)
}

func read(_ path: String) throws -> (samples: [Float], rate: Double) {
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
    let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: buffer)
    return (Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength))), file.processingFormat.sampleRate)
}

/// Deterministic noise in -1 … 1.
func random() -> Float {
    seed = seed &* 6364136223846793005 &+ 1442695040888963407
    return Float(Int32(truncatingIfNeeded: seed >> 33)) / Float(Int32.max) * 2
}

/// Level of the louder half-second pieces (speech, not the pauses).
func speechLevel(_ samples: [Float], rate: Double) -> Float {
    let size = Int(rate / 2)
    var levels: [Float] = []
    var index = 0
    while index + size <= samples.count {
        var value: Float = 0
        samples.withUnsafeBufferPointer { vDSP_rmsqv($0.baseAddress! + index, 1, &value, vDSP_Length(size)) }
        levels.append(value)
        index += size
    }
    levels.sort()
    return levels.isEmpty ? 0 : max(levels[levels.count * 3 / 4], 1e-6)
}

var (samples, rate) = try read(arguments[0])
let dryLevel = speechLevel(samples, rate: rate)

if rt60 > 0 {
    // Direct sound, then a tail that falls by 60 dB in rt60 seconds.
    let length = Int(rt60 * rate)
    var tail = (0 ..< length).map { index in random() * Float(exp(-6.9078 * Double(index) / (rt60 * rate))) }
    for index in 0 ..< min(Int(0.004 * rate), length) { tail[index] = 0 }
    var energy: Float = 0
    vDSP_svesq(tail, 1, &energy, vDSP_Length(length))
    let scale = Float(sqrt((1 - direct) / Double(max(energy, 1e-9))))
    var response = tail.map { $0 * scale }
    response[0] = Float(sqrt(direct))
    // vDSP_conv correlates: reverse the response for a convolution.
    let reversed = [Float](response.reversed())
    let padded = [Float](repeating: 0, count: length - 1) + samples
    var wet = [Float](repeating: 0, count: samples.count)
    vDSP_conv(padded, 1, reversed, 1, &wet, 1, vDSP_Length(samples.count), vDSP_Length(length))
    samples = wet
}

if let noiseDB {
    // Room noise: white noise through a one-pole low-pass (most energy below about 500 Hz).
    var state: Float = 0
    var noise = samples.indices.map { _ -> Float in
        state = 0.9 * state + 0.1 * random()
        return state
    }
    var level: Float = 0
    vDSP_rmsqv(noise, 1, &level, vDSP_Length(noise.count))
    var gain = dryLevel / max(level, 1e-9) * Float(pow(10, -noiseDB / 20))
    vDSP_vsmul(noise, 1, &gain, &noise, 1, vDSP_Length(noise.count))
    vDSP_vadd(samples, 1, noise, 1, &samples, 1, vDSP_Length(samples.count))
}

if let babblePath {
    let (babble, babbleRate) = try read(babblePath)
    precondition(babbleRate == rate, "The babble must have the recording's sample rate.")
    let gain = dryLevel / speechLevel(babble, rate: rate) * Float(pow(10, -babbleDB / 20))
    for index in samples.indices { samples[index] += gain * babble[index % babble.count] }
}

if agc {
    // Gain follows the level of the last second slowly, towards the overall speech level,
    // raising by at most 12 dB and never lowering by more than 6 dB.
    let target = speechLevel(samples, rate: rate)
    var power = target * target
    let attack = Float(exp(-1 / (0.3 * rate))), release = Float(exp(-1 / (2.0 * rate)))
    for index in samples.indices {
        let value = samples[index] * samples[index]
        let rateOfChange = value > power ? attack : release
        power = rateOfChange * power + (1 - rateOfChange) * value
        let gain = min(max(target / max(sqrt(power), 1e-6), 0.5), 4)
        samples[index] *= gain
    }
}

var peak: Float = 0
vDSP_maxmgv(samples, 1, &peak, vDSP_Length(samples.count))
if peak > 0.98 { var gain = 0.98 / peak; vDSP_vsmul(samples, 1, &gain, &samples, 1, vDSP_Length(samples.count)) }

let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
                               AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
// In a scope of its own: the file is complete only once the writer is released.
do {
    let output = try AVAudioFile(forWriting: URL(fileURLWithPath: arguments[1]), settings: settings)
    let buffer = AVAudioPCMBuffer(pcmFormat: output.processingFormat, frameCapacity: AVAudioFrameCount(samples.count))!
    buffer.frameLength = AVAudioFrameCount(samples.count)
    samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
    try output.write(from: buffer)
}
