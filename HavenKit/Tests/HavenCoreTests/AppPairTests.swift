import Foundation
import Testing
@testable import HavenCore

struct AppPairTests {
    private static func haven(_ build: String, oldestPortal: Int? = nil) -> [String: Any] {
        var info: [String: Any] = ["CFBundleVersion": build]
        info[AppPair.oldestPortalKey] = oldestPortal
        return info
    }

    private static func portal(_ build: String, oldestHaven: Int? = nil) -> [String: Any] {
        var info: [String: Any] = ["CFBundleVersion": build]
        info[AppPair.oldestHavenKey] = oldestHaven
        return info
    }

    private static func infoFile(_ name: String) throws -> [String: Any] {
        let file = URL(filePath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "Config/\(name)")
        let list = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil)
        return try #require(list as? [String: Any])
    }

    @Test func aPortalThatIsTooOldForHavenNeedsAnUpdate() {
        #expect(AppPair.appThatNeedsAnUpdate(haven: Self.haven("220", oldestPortal: 212), portal: Self.portal("211")) == .portal)
    }

    @Test func aHavenThatIsTooOldForPortalNeedsAnUpdate() {
        #expect(AppPair.appThatNeedsAnUpdate(haven: Self.haven("211"), portal: Self.portal("220", oldestHaven: 212)) == .haven)
    }

    @Test func anOlderAppThatStillWorksNeedsNoUpdate() {
        #expect(AppPair.appThatNeedsAnUpdate(haven: Self.haven("230", oldestPortal: 212), portal: Self.portal("212", oldestHaven: 212)) == nil)
        #expect(AppPair.appThatNeedsAnUpdate(haven: Self.haven("212"), portal: Self.portal("230", oldestHaven: 212)) == nil)
    }

    @Test func twoAppsOfBeforeTheNumbersNeedNoUpdate() {
        #expect(AppPair.appThatNeedsAnUpdate(haven: Self.haven("212"), portal: Self.portal("211")) == nil)
    }

    @Test func aBuildOfTheSourceNeedsNoUpdate() {
        #expect(AppPair.appThatNeedsAnUpdate(haven: Self.haven("1", oldestPortal: 212), portal: Self.portal("1", oldestHaven: 212)) == nil)
    }

    @Test func anAppWithoutABuildNeedsNoUpdate() {
        #expect(AppPair.appThatNeedsAnUpdate(haven: Self.haven("220", oldestPortal: 212), portal: [:]) == nil)
        #expect(AppPair.appThatNeedsAnUpdate(haven: [:], portal: Self.portal("220", oldestHaven: 212)) == nil)
    }

    @Test func eachMacAppNamesTheOldestBuildOfTheOtherOne() throws {
        #expect(try Self.infoFile("Haven-Info.plist")[AppPair.oldestPortalKey] as? Int == 212)
        #expect(try Self.infoFile("PortalMac-Info.plist")[AppPair.oldestHavenKey] as? Int == 212)
    }

    @Test func onlyAPortalWithTheNumberKnowsTheUpdateLink() {
        #expect(AppPair.portalKnowsTheUpdateLink(Self.portal("220", oldestHaven: 212)))
        #expect(!AppPair.portalKnowsTheUpdateLink(Self.portal("212")))
    }
}
