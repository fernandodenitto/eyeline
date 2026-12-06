// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Eyeline",
    // Liquid Glass (glassEffect, GlassEffectContainer, glass button styles) starts at macOS 26.
    platforms: [.macOS(.v26)],
    targets: [
        // Pure Foundation: Markdown parsing, document model, scroll maths, library scan,
        // and the MCP protocol core shared by the app and the MCP server.
        .target(name: "EyelineCore"),
        // The app: AppKit panels, SwiftUI windows, Carbon hotkeys.
        .executableTarget(
            name: "Eyeline",
            dependencies: ["EyelineCore"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        // stdio MCP server that bridges agents to the running app. Ships inside the bundle.
        .executableTarget(name: "eyeline-mcp", dependencies: ["EyelineCore"]),
        .testTarget(name: "EyelineCoreTests", dependencies: ["EyelineCore"]),
    ]
)
