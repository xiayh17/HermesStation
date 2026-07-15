// swift-tools-version: 6.2
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "HermesStation",
    platforms: [
        .macOS(.v14),
    ],
    targets: [
        // 铁的层：确定性内核（状态快照、对账、路径、解析、子进程）。
        // 100% 可测试，不 import SwiftUI/AppKit。
        .target(
            name: "HermesStationKit",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
            ]
        ),
        // 菜单栏 GUI（Kit 的一个客户端）。
        .executableTarget(
            name: "HermesStation",
            dependencies: ["HermesStationKit"]
        ),
        .testTarget(
            name: "HermesStationKitTests",
            dependencies: ["HermesStationKit"]
        ),
    ]
)
