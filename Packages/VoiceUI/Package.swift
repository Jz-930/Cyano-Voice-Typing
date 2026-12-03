// swift-tools-version: 6.2
// VoiceUI：浮窗、菜单栏菜单、设置窗口、首次引导的 SwiftUI 界面。
// 只依赖系统框架，不依赖 VoiceCore / VoiceEngines / SystemKit，不引入第三方依赖。
// 界面由本包自己定义的朴素状态类型和回调驱动，由 App 把各包组装起来。

import PackageDescription

let package = Package(
    name: "VoiceUI",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "VoiceUI", targets: ["VoiceUI"]),
        // 演示入口：把浮窗各状态按时间线自动走一遍，并能看菜单、设置、引导。
        .executable(name: "VoiceUIDemo", targets: ["VoiceUIDemo"]),
    ],
    targets: [
        .target(
            name: "VoiceUI",
            resources: [.process("Resources")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .executableTarget(
            name: "VoiceUIDemo",
            dependencies: ["VoiceUI"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "VoiceUITests",
            dependencies: ["VoiceUI"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
