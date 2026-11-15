// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Velo",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "Velo", targets: ["Velo"]),
        .executable(name: "velo-mcp", targets: ["VeloMCP"]),
    ],
    targets: [
        // Pure, UI-free domain logic. Everything here is unit tested.
        .target(
            name: "VeloCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // The macOS app: capture pipeline, camera, windows and SwiftUI views.
        .executableTarget(
            name: "Velo",
            dependencies: ["VeloCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Stdio Model Context Protocol server exposing Velo's library to AI agents.
        .executableTarget(
            name: "VeloMCP",
            dependencies: ["VeloCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "VeloCoreTests",
            dependencies: ["VeloCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
