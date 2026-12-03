// swift-tools-version: 6.0
import PackageDescription

// 千问识别引擎。依赖版本固定，改动先经统筹。
// 必须用 xcodebuild 构建和测试：swift build 不生成 MLX 的 Metal 着色器库。
let package = Package(
    name: "VoiceEngines",
    platforms: [.macOS("26.0")],
    products: [.library(name: "VoiceEngines", targets: ["VoiceEngines"])],
    dependencies: [
        .package(path: "../VoiceCore"),
        .package(url: "https://github.com/soniqo/speech-swift",
                 revision: "acc12681e84cbeab885130fab740a8e3db95a5f1"),
        .package(url: "https://github.com/ml-explore/mlx-swift", exact: "0.31.6"),
    ],
    targets: [
        .target(name: "VoiceEngines", dependencies: [
            "VoiceCore",
            .product(name: "Qwen3ASR", package: "speech-swift"),
            .product(name: "SpeechVAD", package: "speech-swift"),
            .product(name: "MLX", package: "mlx-swift"),
            .product(name: "MLXNN", package: "mlx-swift"),
        ]),
        .testTarget(name: "VoiceEnginesTests", dependencies: ["VoiceEngines"]),
    ]
)
