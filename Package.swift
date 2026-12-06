// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Eyeline",
    platforms: [.macOS(.v15)],
    targets: [
        // Pure Foundation: Markdown parsing, document model, scroll maths, library scan.
        .target(name: "EyelineCore"),
        // The app: AppKit panels, SwiftUI windows, Carbon hotkeys.
        .executableTarget(
            name: "Eyeline",
            dependencies: ["EyelineCore"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(name: "EyelineCoreTests", dependencies: ["EyelineCore"]),
    ]
)
