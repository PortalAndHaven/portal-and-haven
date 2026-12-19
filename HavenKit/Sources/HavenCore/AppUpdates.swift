import Foundation

// The update check of the Haven app and of Portal for the Mac. The apps use Sparkle for the check.
// This part has the decisions that need no screen, so a package test can check them.
public enum AppUpdates {
    // The keys of Sparkle in the Info.plist of an app.
    public static let updateListKey = "SUFeedURL"
    public static let publicKeyKey = "SUPublicEDKey"
    public static let checksAutomaticallyKey = "SUEnableAutomaticChecks"

    // Why an app has no update check.
    public enum Obstacle: Equatable, Sendable {
        // A release must not replace a build of the source.
        case debugBuild
        // Without the public key, the app cannot know that an update is from the developer.
        case noPublicKey
        // The app does not know where the list of the updates is.
        case noUpdateList
    }

    // Nil when the app can check for updates. `info` is the Info.plist of the app.
    public static func obstacle(isDebugBuild: Bool, info: [String: Any]) -> Obstacle? {
        if isDebugBuild {
            return .debugBuild
        }
        guard let key = filled(info[publicKeyKey]) else {
            return .noPublicKey
        }
        // A build setting that the build did not fill in stays in the file with its name.
        if key.hasPrefix("$(") {
            return .noPublicKey
        }
        guard let address = filled(info[updateListKey]), let list = URL(string: address), list.scheme == "https", list.host() != nil else {
            return .noUpdateList
        }
        return nil
    }

    // What the switch of the automatic check shows before the user changed it.
    public static func checksAutomaticallyAtFirst(info: [String: Any]) -> Bool {
        info[checksAutomaticallyKey] as? Bool ?? false
    }

    // "Haven 1.0.0": the name of the app and its version, for the tab "Updates".
    public static func versionText(appName: String, info: [String: Any]) -> String {
        guard let version = filled(info["CFBundleShortVersionString"]) else {
            return appName
        }
        return "\(appName) \(version)"
    }

    private static func filled(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        return text
    }
}
