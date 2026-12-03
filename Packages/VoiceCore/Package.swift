// swift-tools-version: 6.0
import PackageDescription

// 不依赖任何模型库的纯逻辑：引擎接口及相关类型、文本评测工具。
let package = Package(
    name: "VoiceCore",
    platforms: [.macOS("26.0")],
    products: [.library(name: "VoiceCore", targets: ["VoiceCore"])],
    targets: [
        .target(name: "VoiceCore"),
        .testTarget(name: "VoiceCoreTests", dependencies: ["VoiceCore"]),
    ]
)
