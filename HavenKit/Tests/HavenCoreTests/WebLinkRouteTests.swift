import Foundation
import Testing
@testable import HavenCore

struct WebLinkRouteTests {
    private let chrome = "com.google.Chrome"
    private let startOfTheUser = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func aLinkGoesThroughMacOSWhenOnlyTheBrowserOfTheUserRuns() throws {
        let link = try #require(URL(string: "https://example.com"))

        let route = WebLinkRoute(link: link, browser: chrome, startTimes: [startOfTheUser])

        #expect(route == .macOS)
    }

    @Test func aLinkGoesThroughMacOSWhenNoBrowserRuns() throws {
        let link = try #require(URL(string: "https://example.com"))

        let route = WebLinkRoute(link: link, browser: chrome, startTimes: [])

        #expect(route == .macOS)
    }

    @Test(arguments: ["https://example.com", "HTTP://localhost:8080"])
    func aLinkGoesToTheProfileOfTheUserWhileATestToolHasACopy(text: String) throws {
        let link = try #require(URL(string: text))

        let route = WebLinkRoute(link: link, browser: chrome, startTimes: [nil, startOfTheUser])

        #expect(route == .profileOfTheUser)
    }

    @Test func aLinkGoesToTheProfileOfTheUserWhenOnlyTheCopyOfATestToolRuns() throws {
        let link = try #require(URL(string: "https://example.com"))

        let route = WebLinkRoute(link: link, browser: chrome, startTimes: [nil])

        #expect(route == .profileOfTheUser)
    }

    @Test func aLinkGoesToTheProfileOfTheUserWhenMacOSStartedBothCopies() throws {
        let link = try #require(URL(string: "https://example.com"))

        let route = WebLinkRoute(link: link, browser: chrome, startTimes: [startOfTheUser, startOfTheUser])

        #expect(route == .profileOfTheUser)
    }

    @Test func aBrowserThatIsNotMadeWithChromiumGetsTheLinkThroughMacOS() throws {
        let link = try #require(URL(string: "https://example.com"))

        let route = WebLinkRoute(link: link, browser: "com.apple.Safari", startTimes: [nil, startOfTheUser])

        #expect(route == .macOS)
    }

    @Test(arguments: ["mailto:someone@example.com", "txmt://open?url=file:///tmp/a.txt"])
    func aLinkThatIsNoWebLinkGoesThroughMacOS(text: String) throws {
        let link = try #require(URL(string: text))

        let route = WebLinkRoute(link: link, browser: chrome, startTimes: [nil, startOfTheUser])

        #expect(route == .macOS)
    }
}
