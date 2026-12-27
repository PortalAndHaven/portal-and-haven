// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "HavenKit",
    platforms: [
        .macOS("27.0"),
        .iOS("27.0"),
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
        .library(name: "HavenLink", targets: ["HavenLink"]),
        .library(name: "HavenNoise", targets: ["HavenNoise"]),
        .library(name: "HavenAdapters", targets: ["HavenAdapters"]),
        .library(name: "HavenCrashReports", targets: ["HavenCrashReports"]),
        .library(name: "HavenHelper", targets: ["HavenHelper"]),
        .executable(name: "haven", targets: ["haven"]),
        .executable(name: "haven-keeper", targets: ["haven-keeper"]),
        .executable(name: "havend", targets: ["havend"]),
        .executable(name: "haven-helper", targets: ["haven-helper"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.5.0"),
        .package(url: "https://github.com/getsentry/sentry-cocoa", from: "9.37.0"),
    ],
    targets: [
        // libghostty-vt, the terminal engine of Ghostty. Config/ghostty-vt.sh builds it.
        .binaryTarget(name: "GhosttyVt", path: "Vendor/ghostty-vt.xcframework"),
        // Swift code must not run between fork and exec, so the start of a program on a
        // pseudo-terminal is in C. The signal handlers are in C for the same reason.
        .target(name: "CHavenSystem"),
        .target(name: "HavenCore", dependencies: ["CHavenSystem"]),
        // The handshake and the encryption of a connection over a network. It has no network code.
        .target(name: "HavenNoise"),
        // The models that a client and the daemon share. Portal and the Haven app use them too.
        .target(name: "HavenLink", dependencies: ["HavenCore"]),
        // The messages of a keeper and of the daemon with their clients.
        .target(name: "HavenWire", dependencies: ["HavenCore", "HavenLink", "HavenNoise"]),
        // The copy of the screen that the keeper uses for a redraw.
        .target(name: "HavenScreen", dependencies: ["GhosttyVt", "HavenCore"]),
        .target(name: "HavenKeeper", dependencies: ["CHavenSystem", "HavenCore", "HavenLink", "HavenWire", "HavenScreen"]),
        // The client does not use the terminal engine. The terminal of the user draws the session.
        .target(name: "HavenClient", dependencies: ["CHavenSystem", "HavenCore", "HavenWire", "HavenLink", "HavenNoise"]),
        // Each program is one line that calls its library. So a target of the Xcode project and a
        // build with `swift build` use the same code.
        .target(name: "HavenCommands", dependencies: [
            "HavenCore",
            "HavenWire",
            "HavenLink",
            "HavenClient",
            "HavenMCP",
            // For a session with a keeper of an older version: see `SessionTalk`.
            "HavenScreen",
            .product(name: "ArgumentParser", package: "swift-argument-parser"),
        ]),
        // The protocol of an MCP server. It knows nothing of Haven.
        .target(name: "HavenMCP", dependencies: ["HavenCore"]),
        .executableTarget(name: "haven", dependencies: ["HavenCommands"]),
        .target(name: "HavenKeeperTool", dependencies: [
            "HavenCore",
            "HavenWire",
            "HavenKeeper",
            .product(name: "ArgumentParser", package: "swift-argument-parser"),
        ]),
        .executableTarget(name: "haven-keeper", dependencies: ["HavenKeeperTool"]),
        .target(name: "HavenDaemon", dependencies: ["CHavenSystem", "HavenCore", "HavenWire", "HavenClient", "HavenLink", "HavenNoise", "HavenAdapters", "HavenHelper"]),
        .executableTarget(name: "havend", dependencies: ["HavenDaemon", "HavenCrashReports"]),
        // It runs as an administrator and keeps a closed MacBook awake. So it has as little code as
        // possible.
        .target(name: "HavenHelper", dependencies: ["HavenCore"]),
        .executableTarget(name: "haven-helper", dependencies: ["HavenHelper"]),
        // The Haven app, havend and Portal send their crashes to Sentry. The product Sentry is a
        // static library, so havend needs no folder for frameworks.
        .target(name: "HavenCrashReports", dependencies: [
            "HavenCore",
            .product(name: "Sentry", package: "sentry-cocoa"),
        ]),
        // The adapters connect an AI tool to the command `haven report`. The Haven app installs
        // them, and the daemon reads how a tool opens an old conversation.
        .target(name: "HavenAdapters", dependencies: ["HavenCore"]),
        // The places of the programs of this build and of a home folder for a test.
        .target(name: "HavenTestSupport", dependencies: ["HavenCore", "HavenClient"], path: "Tests/HavenTestSupport"),
        .testTarget(name: "HavenCoreTests", dependencies: ["HavenCore"]),
        .testTarget(name: "HavenNoiseTests", dependencies: ["HavenNoise"]),
        .testTarget(name: "HavenHelperTests", dependencies: ["HavenHelper"]),
        .testTarget(name: "HavenCrashReportsTests", dependencies: [
            "HavenCrashReports",
            "HavenCore",
            .product(name: "Sentry", package: "sentry-cocoa"),
        ]),
        // These tests start real sessions, the daemon and the haven tool. So they need the three programs.
        .testTarget(name: "HavenDaemonTests", dependencies: ["HavenDaemon", "HavenLink", "HavenCore", "HavenWire", "HavenClient", "HavenNoise", "HavenAdapters", "HavenScreen", "HavenTestSupport", "haven", "haven-keeper", "havend"]),
        .testTarget(name: "HavenWireTests", dependencies: ["HavenWire", "HavenLink", "HavenCore", "HavenNoise"]),
        // These tests run the extension of an adapter, which is in the folder Adapters of the repository.
        .testTarget(name: "HavenAdaptersTests", dependencies: ["HavenAdapters", "HavenCore"]),
        .testTarget(name: "HavenScreenTests", dependencies: ["HavenScreen"]),
        .testTarget(name: "HavenMCPTests", dependencies: ["HavenMCP"]),
        // These tests run the haven tool with the daemon and real sessions.
        .testTarget(name: "HavenCommandsTests", dependencies: ["HavenCommands", "HavenMCP", "HavenClient", "HavenWire", "HavenLink", "HavenCore", "HavenNoise", "HavenTestSupport", "haven", "haven-keeper", "havend"]),
        .testTarget(name: "HavenClientTests", dependencies: ["HavenClient", "HavenWire", "HavenLink", "HavenCore", "HavenNoise", "HavenTestSupport"]),
        // These tests start real sessions, so they need the two programs.
        .testTarget(name: "HavenKeeperTests", dependencies: ["HavenKeeper", "HavenClient", "HavenWire", "HavenCore", "HavenScreen", "HavenTestSupport", "haven", "haven-keeper"]),
    ]
)
