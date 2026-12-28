import Foundation

// The update check of the Haven app and of Portal for the Mac. The apps use Sparkle for the check.
// This part has the decisions that need no screen, so a package test can check them.
public enum AppUpdates {
    // The keys of Sparkle in the Info.plist of an app.
    public static let updateListKey = "SUFeedURL"
    public static let publicKeyKey = "SUPublicEDKey"
    public static let checksAutomaticallyKey = "SUEnableAutomaticChecks"
    public static let permitsAutomaticInstallKey = "SUAllowsAutomaticUpdates"
    public static let installsAutomaticallyKey = "SUAutomaticallyUpdate"

    // The repository with the releases, as the start of an address without `https://`.
    public static let repository = "github.com/PortalAndHaven/portal-and-haven"

    // The page of the newest release, with the two apps for the Mac.
    public static let newestRelease = URL(string: "https://\(repository)/releases/latest")!

    // After "Not now", the question about a downloaded update comes again after this time.
    public static let timeUntilTheQuestionComesAgain: TimeInterval = 3600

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

    // What the switch "Install updates automatically" shows before the user changed it.
    public static func installsAutomaticallyAtFirst(info: [String: Any]) -> Bool {
        info[installsAutomaticallyKey] as? Bool ?? false
    }

    // Sparkle downloads an update by itself only after a check of its own, and only in an app that
    // permits it. So the switch "Install updates automatically" does nothing in each other case.
    public static func canInstallAutomatically(checksAutomatically: Bool, info: [String: Any]) -> Bool {
        checksAutomatically && (info[permitsAutomaticInstallKey] as? Bool ?? true)
    }

    // The question "Update ready" is only for a user who turned on the switch. The user can turn it
    // off while a downloaded update waits. Then the update installs when the app quits, with no
    // question.
    public static func asksAboutADownloadedUpdate(installsAutomatically: Bool) -> Bool {
        installsAutomatically
    }

    // The app that asks the question. A restart of Haven and a restart of Portal do different
    // things to the sessions, so each app says what is true for it.
    public enum UpdatedApp: Equatable, Sendable {
        case haven
        case portal(havenName: String)
    }

    // The texts of the question "Update ready", as in the drawings "Update ready" and
    // "Update ready · Mac".
    public struct ReadyQuestion: Equatable, Sendable {
        public let title: String
        public let message: String
        public let whatsNew: String
        // The page of the release on GitHub, with its notes.
        public let releaseNotes: URL?
    }

    // An app with no Dock icon cannot count on the update window of Sparkle. The window goes
    // behind the windows of the other apps, and no Dock icon leads back to it. So such an app
    // shows an update that waits for the user in a place of its own, for as long as it waits.
    public static func showsAWaitingUpdateItself(hasDockIcon: Bool) -> Bool {
        !hasDockIcon
    }

    // After a check that the user did not ask for, Sparkle opens its update window by itself. In
    // an app with no Dock icon the window then opens behind the other windows, where the user
    // does not see it. That app keeps the window closed until the user asks for it. Sparkle still
    // opens the window when it comes in front, as it does just after the app started.
    public static func sparkleOpensItsWindowByItself(hasDockIcon: Bool, theWindowComesInFront: Bool) -> Bool {
        hasDockIcon || theWindowComesInFront
    }

    // The texts of the box about an update that waits, as in the drawing "Menu bar panel · Update
    // available".
    public struct WaitingUpdate: Equatable, Sendable {
        public let title: String
        public let message: String
        public let button: String
        // What VoiceOver says for the menu bar icon with the mark.
        public let iconLabel: String
    }

    public static func waitingUpdate(appName: String, version: String) -> WaitingUpdate {
        WaitingUpdate(
            title: "\(appName) \(version) is available",
            message: sessionsKeepRunning(appName: appName),
            button: "Update…",
            iconLabel: "\(appName), update available"
        )
    }

    private static func sessionsKeepRunning(appName: String) -> String {
        "Your sessions keep running while \(appName) restarts."
    }

    public static func readyQuestion(for app: UpdatedApp, appName: String, version: String) -> ReadyQuestion {
        let afterTheVersion = switch app {
        case .haven: sessionsKeepRunning(appName: appName)
        case .portal(let havenName): "\(appName) closes for a moment, and your sessions keep running in \(havenName)."
        }
        let tag = "v\(version)".addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""

        return ReadyQuestion(
            title: "A new version of \(appName)",
            message: "\(appName) \(version) is ready to install. \(afterTheVersion)",
            whatsNew: "What's new in \(version)",
            releaseNotes: tag.isEmpty ? nil : URL(string: "https://\(repository)/releases/tag/\(tag)")
        )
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
