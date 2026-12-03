// swift-tools-version: 6.0
import PackageDescription

// 核心线的引擎测量工具。用 Tools/core/engine-bench.sh 构建和运行（xcodebuild，Release）。
let package = Package(
    name: "EngineBench",
    platforms: [.macOS("26.0")],
    products: [.executable(name: "engine-bench", targets: ["EngineBench"])],
    dependencies: [
        .package(path: "../../../Packages/VoiceCore"),
        .package(path: "../../../Packages/VoiceEngines"),
        .package(url: "https://github.com/ml-explore/mlx-swift", exact: "0.31.6"),
    ],
    targets: [
        .executableTarget(name: "EngineBench", dependencies: [
            "VoiceCore",
            "VoiceEngines",
            .product(name: "MLX", package: "mlx-swift"),
        ]),
    ]
)
