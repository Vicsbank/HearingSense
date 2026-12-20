// swift-tools-version: 6.2
// QwenRuntime (Window 9): Qwen3.5-4B (MLX, 4-bit) as Hearing Sense's primary summarization engine.
//
// A separate package so that HearingSenseKit — and every `swift test` of it — stays free of MLX
// (which needs the Metal toolchain to build). The app links `QwenRuntime`; everything that is
// not the model itself (prompts' parsing, the engine abstraction, fallback, checks) lives in
// HearingSenseKit and is tested there.
//
// Pinned runtime: mlx-swift-lm 3.32.3 (Qwen3.5 architecture "qwen3_5" is implemented in
// MLXLLM/Models/Qwen35.swift), mlx-swift 0.32.3, swift-transformers (tokenizer + chat template).
import PackageDescription

let package = Package(
    name: "QwenRuntime",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [
        .library(name: "QwenRuntime", targets: ["QwenRuntime"]),
        .executable(name: "hs-qwen-probe", targets: ["QwenProbe"]),
        .executable(name: "hs-qwen-eval", targets: ["QwenEval"]),
    ],
    dependencies: [
        .package(path: "../HearingSenseKit"),
        // Pinned upstream sources + Simulator CPU adapters, materialized by
        // tools/prepare_qwen_runtime.py. Metal remains the real-device/Mac backend.
        .package(path: "../RuntimeDependencies/mlx-swift-lm"),
        .package(url: "https://github.com/huggingface/swift-transformers", from: "1.3.0"),
    ],
    targets: [
        .target(
            name: "QwenRuntime",
            dependencies: [
                .product(name: "ConversationUnderstanding", package: "HearingSenseKit"),
                .product(name: "MLXLLM", package: "mlx-swift-lm"),
                .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
                .product(name: "Tokenizers", package: "swift-transformers"),
            ]),
        .executableTarget(
            name: "QwenProbe", dependencies: ["QwenRuntime", .product(name: "ConversationUnderstanding", package: "HearingSenseKit")],
            path: "Sources/hs-qwen-probe"),
        .executableTarget(
            name: "QwenEval",
            dependencies: ["QwenRuntime", .product(name: "ConversationUnderstanding", package: "HearingSenseKit"),
                           .product(name: "SemanticEvaluation", package: "HearingSenseKit"),
                           .product(name: "SpeakerDiarization", package: "HearingSenseKit"),
                           .product(name: "SummaryPostprocessing", package: "HearingSenseKit")],
            path: "Sources/hs-qwen-eval"),
        .testTarget(name: "QwenRuntimeTests", dependencies: ["QwenRuntime"]),
    ]
)
