import Foundation

// Haven and Portal on the same Mac get an update one after the other. After some updates, the two can
// only talk to each other when both have the new version. Each app has the number of the oldest build of the
// other app that it works with in its Info.plist. So the newer app decides, also for an older app that knows
// nothing about the change.
public enum AppPair {
    public static let oldestPortalKey = "OldestPortalBuild"
    public static let oldestHavenKey = "OldestHavenBuild"

    public enum App: Equatable, Sendable {
        case haven
        case portal
    }

    // The texts for the bar of Portal, as in the drawing "Home · Mac · Portal needs an update".
    public struct Notice: Equatable, Sendable {
        public let title: String
        public let message: String
        public let button: String
    }

    // Each parameter is the Info.plist of an app. Nil when the two work together.
    public static func appThatNeedsAnUpdate(haven: [String: Any], portal: [String: Any]) -> App? {
        if let build = build(of: portal), let oldest = number(haven[oldestPortalKey]), build < oldest {
            return .portal
        }
        if let build = build(of: haven), let oldest = number(portal[oldestHavenKey]), build < oldest {
            return .haven
        }
        return nil
    }

    // A Portal of before this number does not know `PortalLink.checkForUpdates`.
    public static func portalKnowsTheUpdateLink(_ portal: [String: Any]) -> Bool {
        portal[oldestHavenKey] != nil
    }

    public static func noticeInPortal(for app: App) -> Notice {
        switch app {
        case .portal:
            Notice(
                title: "Portal needs an update",
                message: "Haven on this Mac is newer than Portal. Update Portal to open your sessions. They keep running.",
                button: "Update…"
            )
        case .haven:
            Notice(
                title: "Haven needs an update",
                message: "Portal is newer than Haven on this Mac. Update Haven to open your sessions. They keep running.",
                button: "Get Haven…"
            )
        }
    }

    // The box of the panel of Haven, as in the drawing "Menu bar panel · Portal needs an update".
    public static func boxInHaven(for app: App) -> AppUpdates.WaitingUpdate {
        switch app {
        case .portal:
            AppUpdates.WaitingUpdate(
                title: "Portal needs an update too",
                message: "It can open your sessions again after that.",
                button: "Update…",
                iconLabel: "Haven, Portal needs an update"
            )
        case .haven:
            AppUpdates.WaitingUpdate(
                title: "Haven needs an update",
                message: "Portal can open your sessions again after that.",
                button: "Update…",
                iconLabel: "Haven needs an update"
            )
        }
    }

    // A build of the source has the number 1, which tells nothing about its age.
    private static func build(of app: [String: Any]) -> Int? {
        guard let build = number(app["CFBundleVersion"]), build > 1 else {
            return nil
        }
        return build
    }

    private static func number(_ value: Any?) -> Int? {
        if let text = value as? String {
            return Int(text)
        }
        return value as? Int
    }
}
