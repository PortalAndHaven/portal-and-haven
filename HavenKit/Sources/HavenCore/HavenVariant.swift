import Foundation

// A debug build gives the apps Haven Dev and Portal Dev. They have their own bundle ids, folders,
// daemon and sessions. So they run next to the installed Haven and Portal, and work on the code
// does not touch a session of the installed apps.
//
// The bundle id decides, not the DEBUG flag. The daemon, the keeper and the haven tool each have
// an id in their own executable. A program without one of our ids is a dev program. So a build
// with `swift build` stays away from the sessions of the installed apps.
public enum HavenVariant: Sendable {
    case release
    case dev

    public static let current = variant(for: Bundle.main.bundleIdentifier)

    public static func variant(for bundleIdentifier: String?) -> HavenVariant {
        guard let bundleIdentifier else {
            return .dev
        }

        let devApps = [HavenVariant.dev.havenBundleIdentifier, HavenVariant.dev.portalBundleIdentifier]
        if devApps.contains(where: { bundleIdentifier.isPart(of: $0) }) {
            return .dev
        }

        let releaseApps = [HavenVariant.release.havenBundleIdentifier, HavenVariant.release.portalBundleIdentifier]
        if releaseApps.contains(where: { bundleIdentifier.isPart(of: $0) }) {
            return .release
        }

        return .dev
    }

    public var havenName: String {
        switch self {
        case .release: "Haven"
        case .dev: "Haven Dev"
        }
    }

    public var portalName: String {
        switch self {
        case .release: "Portal"
        case .dev: "Portal Dev"
        }
    }

    public var havenBundleIdentifier: String {
        switch self {
        case .release: "nl.roodfruit.haven"
        case .dev: "nl.roodfruit.haven.dev"
        }
    }

    public var portalBundleIdentifier: String {
        switch self {
        case .release: "nl.roodfruit.portal"
        case .dev: "nl.roodfruit.portaldev"
        }
    }

    // The folder of the sockets in the home folder of the user. The path of a socket must be short.
    public var homeFolderName: String {
        switch self {
        case .release: ".haven"
        case .dev: ".haven-dev"
        }
    }

    // The folder of the state and of the logs of the daemon, in Application Support.
    public var supportFolderName: String {
        havenName
    }

    // The folder of the files that Portal on a different device sent, in the temporary folder of
    // the user.
    public var filesFolderName: String {
        switch self {
        case .release: "haven-files"
        case .dev: "haven-dev-files"
        }
    }

    // The port on which Haven listens for the devices. The numbers spell "haven" on the keys of a
    // phone. Haven Dev has its own port, because the two can run on one Mac.
    public var devicePort: UInt16 {
        switch self {
        case .release: 42836
        case .dev: 42837
        }
    }

    public var portalLinkScheme: String {
        switch self {
        case .release: "portal"
        case .dev: "portal-dev"
        }
    }

    // The name of this Haven in the extension that it adds to an AI tool, such as a plugin. The
    // tool keeps one extension for each name. So Haven and Haven Dev each have their own.
    public var extensionName: String {
        switch self {
        case .release: "haven"
        case .dev: "haven-dev"
        }
    }
}

// The ids follow the bundle id of the app. The PRODUCT_BUNDLE_IDENTIFIER of each target in the
// Xcode project must give the same ids for each configuration.
public enum HavenIdentifiers {
    public static let haven = HavenVariant.current.havenBundleIdentifier
    public static let daemon = "\(haven).daemon"
    public static let keeper = "\(haven).keeper"
    public static let tool = "\(haven).cli"
    public static let portal = HavenVariant.current.portalBundleIdentifier
}

private extension String {
    func isPart(of app: String) -> Bool {
        self == app || hasPrefix("\(app).")
    }
}
