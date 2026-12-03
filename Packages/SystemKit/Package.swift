// swift-tools-version: 6.2
// SystemKit：全局快捷键、文字输入、权限、浮窗窗口机制。
// 只依赖系统框架，不依赖识别相关的包，不引入第三方依赖。

import PackageDescription

let package = Package(
    name: "SystemKit",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "SystemKit", targets: ["SystemKit"]),
    ],
    targets: [
        .target(
            name: "SystemKit",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "SystemKitTests",
            dependencies: ["SystemKit"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
