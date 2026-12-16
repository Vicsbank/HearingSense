// swift-tools-version: 6.2
// SpeakerDiarizationRuntime: who spoke when in the audio of a requested summary, on the device.
//
// A separate package so that HearingSenseKit — and every `swift test` of it — stays free of
// third-party code (the same arrangement as QwenRuntime). The app links `SpeakerDiarizationRuntime`;
// everything that is not the models themselves (the audio buffer, the joining with the utterances,
// the archive, the checks) lives in HearingSenseKit and is tested there.
//
// Pinned runtime: FluidAudio 0.18.7 (Apache-2.0), built with its `Diarizer` trait only: no
// text-to-speech and no text-normalization binary. Of FluidAudio this package uses the offline
// pipeline (`OfflineDiarizerManager`: pyannote speaker-diarization-community-1 converted to Core ML,
// VBx clustering). The models (about 21.5 MB, CC-BY-4.0) are loaded from a local folder that
// tools/prepare_diarization_models.py fills; this package never downloads anything.
import PackageDescription

let package = Package(
    name: "SpeakerDiarizationRuntime",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [
        .library(name: "SpeakerDiarizationRuntime", targets: ["SpeakerDiarizationRuntime"]),
        .executable(name: "hs-diarize", targets: ["DiarizeTool"]),
    ],
    dependencies: [
        .package(path: "../HearingSenseKit"),
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.7", traits: ["Diarizer"]),
    ],
    targets: [
        .target(
            name: "SpeakerDiarizationRuntime",
            dependencies: [
                .product(name: "SpeakerDiarization", package: "HearingSenseKit"),
                .product(name: "FluidAudio", package: "FluidAudio"),
            ]),
        .executableTarget(
            name: "DiarizeTool",
            dependencies: ["SpeakerDiarizationRuntime", .product(name: "SpeakerDiarization", package: "HearingSenseKit")],
            path: "Sources/hs-diarize"),
        .testTarget(name: "SpeakerDiarizationRuntimeTests",
                    dependencies: ["SpeakerDiarizationRuntime", .product(name: "SpeakerDiarization", package: "HearingSenseKit")]),
    ]
)
