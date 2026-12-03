// swift-tools-version: 6.0
import PackageDescription

// 源码随仓库分发，由 Tools/offline/sync-speech-swift.sh 核对固定上游提交。
let package = Package(
    name: "SpeechSwiftOffline",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "Qwen3ASR", targets: ["Qwen3ASR"]),
        .library(name: "SpeechVAD", targets: ["SpeechVAD"]),
    ],
    dependencies: [
        .package(url: "https://github.com/ml-explore/mlx-swift", exact: "0.31.6"),
    ],
    targets: [
        .target(name: "AudioCommon", resources: [.copy("Resources/speech-swift-LICENSE.txt")]),
        .target(name: "MLXCommon", dependencies: [
            .product(name: "MLX", package: "mlx-swift"),
            .product(name: "MLXNN", package: "mlx-swift"),
            .product(name: "MLXFFT", package: "mlx-swift"),
            .product(name: "MLXFast", package: "mlx-swift"),
        ]),
        .target(name: "Qwen3ASR", dependencies: [
            "AudioCommon", "MLXCommon",
            .product(name: "MLX", package: "mlx-swift"),
            .product(name: "MLXNN", package: "mlx-swift"),
            .product(name: "MLXFast", package: "mlx-swift"),
        ]),
        .target(name: "SpeechVAD", dependencies: [
            "AudioCommon", "MLXCommon",
            .product(name: "MLX", package: "mlx-swift"),
            .product(name: "MLXNN", package: "mlx-swift"),
        ]),
    ],
    swiftLanguageModes: [.v5]
)
