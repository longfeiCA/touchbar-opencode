// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "OpenCodeTouchBar",
    platforms: [.macOS(.v14)],
    targets: [
        // 用 ObjC 包一层 @try/@catch，调用 Touch Bar 私有 API 时不让异常打死进程
        .target(
            name: "Shim",
            path: "Sources/Shim",
            publicHeadersPath: "include"
        ),
        .executableTarget(
            name: "OpenCodeTouchBar",
            dependencies: ["Shim"],
            path: "Sources/OpenCodeTouchBar",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "ChromeTouchBar",
            dependencies: ["Shim"],
            path: "Sources/ChromeTouchBar",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
