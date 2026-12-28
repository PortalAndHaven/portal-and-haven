import Foundation

// A tool that tests web pages can start a second copy of the browser, with an empty profile. For
// macOS both copies are the same app, so a link can go to the copy of the tool. A browser that is
// made with Chromium and starts with a link gives that link to the copy with the profile of the
// user. So a link takes that way while a copy of a tool runs.
public enum WebLinkRoute: Equatable, Sendable {
    case macOS
    case profileOfTheUser

    private static let chromiumBrowsers: Set<String> = [
        "com.brave.browser",
        "com.google.chrome",
        "com.google.chrome.beta",
        "com.google.chrome.canary",
        "com.google.chrome.dev",
        "com.microsoft.edgemac",
        "com.vivaldi.vivaldi",
        "org.chromium.chromium",
    ]

    // macOS knows the start time only of a copy that macOS itself started, and a tool starts its copy
    // without macOS.
    public init(link: URL, browser: String, startTimes: [Date?]) {
        guard let scheme = link.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
            self = .macOS
            return
        }
        guard Self.chromiumBrowsers.contains(browser.lowercased()) else {
            self = .macOS
            return
        }
        self = startTimes.count > 1 || startTimes.contains(nil) ? .profileOfTheUser : .macOS
    }
}
