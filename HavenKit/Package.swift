// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "HavenKit",
    platforms: [
        .macOS("27.0"),
    ],
    products: [
        .library(name: "HavenCore", targets: ["HavenCore"]),
        .library(name: "HavenWire", targets: ["HavenWire"]),
        .library(name: "HavenScreen", targets: ["HavenScreen"]),
        .library(name: "HavenKeeper", targets: ["HavenKeeper"]),
        .library(name: "HavenClient", targets: ["HavenClient"]),
        .library(name: "HavenCommands", targets: ["HavenCommands"]),
        .library(name: "HavenKeeperTool", targets: ["HavenKeeperTool"]),
        .library(name: "HavenDaemon", targets: ["HavenDaemon"]),
        .executable(name: "haven", targets: ["haven"]),
        .executable(name: "haven-keeper", targets: ["haven-keeper"]),
        .executable(name: "havend", targets: ["havend"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.5.0"),
    ],
    targets: [
        // libghostty-vt, the terminal engine of Ghostty. Config/ghostty-vt.sh builds it.
        .binaryTarget(name: "GhosttyVt", path: "Vendor/ghostty-vt.xcframework"),
        // Swift code must not run between fork and exec, so the start of a program on a
        // pseudo-terminal is in C. The signal handlers are in C for the same reason.
        .target(name: "CHavenSystem"),
        .target(name: "HavenCore", dependencies: ["CHavenSystem"]),
        // The messages between a keeper and a client. Portal uses the same messages later.
        .target(name: "HavenWire", dependencies: ["HavenCore"]),
        // The copy of the screen that the keeper uses for a redraw.
        .target(name: "HavenScreen", dependencies: ["GhosttyVt", "HavenCore"]),
        .target(name: "HavenKeeper", dependencies: ["CHavenSystem", "HavenCore", "HavenWire", "HavenScreen"]),
        // The client does not use the terminal engine. The terminal of the user draws the session.
        .target(name: "HavenClient", dependencies: ["CHavenSystem", "HavenCore", "HavenWire"]),
        // Each program is one line that calls its library. So a target of the Xcode project and a
        // build with `swift build` use the same code.
        .target(name: "HavenCommands", dependencies: [
            "HavenCore",
            "HavenWire",
            "HavenClient",
            .product(name: "ArgumentParser", package: "swift-argument-parser"),
        ]),
        .executableTarget(name: "haven", dependencies: ["HavenCommands"]),
        .target(name: "HavenKeeperTool", dependencies: [
            "HavenCore",
            "HavenWire",
            "HavenKeeper",
            .product(name: "ArgumentParser", package: "swift-argument-parser"),
        ]),
        .executableTarget(name: "haven-keeper", dependencies: ["HavenKeeperTool"]),
        .target(name: "HavenDaemon", dependencies: ["HavenCore"]),
        .executableTarget(name: "havend", dependencies: ["HavenDaemon"]),
        .testTarget(name: "HavenCoreTests", dependencies: ["HavenCore"]),
        .testTarget(name: "HavenWireTests", dependencies: ["HavenWire", "HavenCore"]),
        .testTarget(name: "HavenScreenTests", dependencies: ["HavenScreen"]),
        .testTarget(name: "HavenClientTests", dependencies: ["HavenClient", "HavenWire", "HavenCore"]),
        // These tests start real sessions, so they need the two programs.
        .testTarget(name: "HavenKeeperTests", dependencies: ["HavenKeeper", "HavenClient", "HavenWire", "HavenCore", "HavenScreen", "haven", "haven-keeper"]),
    ]
)
