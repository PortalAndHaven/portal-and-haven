#if os(macOS)
import AppKit
import HavenCore

// Opens a link in the app that the user chose for it. WebLinkRoute has the rule for a browser that
// runs more than one time.
@MainActor
enum WebLinkOpener {
    static func open(_ link: URL) {
        guard let browser = NSWorkspace.shared.urlForApplication(toOpen: link),
              let identifier = Bundle(url: browser)?.bundleIdentifier else {
            NSWorkspace.shared.open(link)
            return
        }

        let copies = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
        let route = WebLinkRoute(link: link, browser: identifier, startTimes: copies.map(\.launchDate))
        guard route == .profileOfTheUser else {
            NSWorkspace.shared.open(link)
            return
        }

        let copyOfTheUser = copies.first { $0.launchDate != nil }
        Task {
            await start(browser, with: link, copyOfTheUser: copyOfTheUser)
        }
    }

    private static func start(_ browser: URL, with link: URL, copyOfTheUser: NSRunningApplication?) async {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.arguments = [link.absoluteString]

        do {
            _ = try await NSWorkspace.shared.openApplication(at: browser, configuration: configuration)
        } catch {
            NSWorkspace.shared.open(link)
            return
        }

        // The new copy gives the link away and quits, so the copy of the user must come to the front.
        if let copyOfTheUser {
            NSApp.yieldActivation(to: copyOfTheUser)
            copyOfTheUser.activate()
        }
    }
}
#endif
