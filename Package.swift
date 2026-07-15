// swift-tools-version: 6.2
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "HermesStation",
    platforms: [
        .macOS(.v14),
    ],
    dependencies: [
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", from: "0.11.0"),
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
        // 菜单栏 GUI（Kit 的客户端之一）。
        .executableTarget(
            name: "HermesStation",
            dependencies: ["HermesStationKit"]
        ),
        // 无头客户端：`hermes-station` CLI + MCP server（agent parity 的入口）。
        .executableTarget(
            name: "hermes-station",
            dependencies: [
                "HermesStationKit",
                .product(name: "MCP", package: "swift-sdk"),
            ]
        ),
        .testTarget(
            name: "HermesStationKitTests",
            dependencies: ["HermesStationKit"]
        ),
    ]
)
