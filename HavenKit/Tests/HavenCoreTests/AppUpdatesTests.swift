import Foundation
import Testing
@testable import HavenCore

struct AppUpdatesTests {
    // The values of a release build. The key is a sample and no key of a real release.
    private static var release: [String: Any] {
        [
            "SUPublicEDKey": "h1Yk3vY0eJ8t2bWcQmZ5x7uN4pLrA6sD9fGgHjKlMnE=",
            "SUFeedURL": "https://github.com/PortalAndHaven/portal-and-haven/releases/download/updates/haven-appcast.xml",
            "SUEnableAutomaticChecks": true,
            "CFBundleShortVersionString": "1.0.0",
        ]
    }

    private static func release(with change: (inout [String: Any]) -> Void) -> [String: Any] {
        var info = release
        change(&info)
        return info
    }

    // The Info.plist of a Mac app in the folder Config of the repository.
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

    @Test func aReleaseWithTheKeyAndTheListChecksForUpdates() {
        #expect(AppUpdates.obstacle(isDebugBuild: false, info: Self.release) == nil)
    }

    @Test func aDebugBuildHasNoUpdateCheck() {
        #expect(AppUpdates.obstacle(isDebugBuild: true, info: Self.release) == .debugBuild)
    }

    @Test(arguments: ["", "  ", "$(UPDATE_PUBLIC_KEY)"])
    func anAppWithNoPublicKeyHasNoUpdateCheck(key: String) {
        let info = Self.release { $0["SUPublicEDKey"] = key }

        #expect(AppUpdates.obstacle(isDebugBuild: false, info: info) == .noPublicKey)
    }

    @Test func anAppWithNoKeyInItsFileHasNoUpdateCheck() {
        let info = Self.release { $0["SUPublicEDKey"] = nil }

        #expect(AppUpdates.obstacle(isDebugBuild: false, info: info) == .noPublicKey)
    }

    @Test(arguments: ["", "http://example.com/appcast.xml", "appcast.xml", "https://"])
    func anAppWithNoSafeUpdateListHasNoUpdateCheck(address: String) {
        let info = Self.release { $0["SUFeedURL"] = address }

        #expect(AppUpdates.obstacle(isDebugBuild: false, info: info) == .noUpdateList)
    }

    @Test func theSwitchStartsWithTheValueOfTheApp() {
        #expect(AppUpdates.checksAutomaticallyAtFirst(info: Self.release))
        #expect(!AppUpdates.checksAutomaticallyAtFirst(info: [:]))
    }

    @Test func theVersionTextNamesTheAppAndItsVersion() {
        #expect(AppUpdates.versionText(appName: "Haven", info: Self.release) == "Haven 1.0.0")
        #expect(AppUpdates.versionText(appName: "Portal Dev", info: [:]) == "Portal Dev")
    }

    // Each installed app keeps the address of its update list. So the address must never change:
    // an app with an old address finds no update anymore.
    @Test(arguments: [
        ("Haven-Info.plist", "https://github.com/PortalAndHaven/portal-and-haven/releases/download/updates/haven-appcast.xml"),
        ("PortalMac-Info.plist", "https://github.com/PortalAndHaven/portal-and-haven/releases/download/updates/portal-appcast.xml"),
    ])
    func theUpdateListOfAnAppKeepsItsAddress(file: String, address: String) throws {
        let info = try Self.infoFile(file)

        #expect(info["SUFeedURL"] as? String == address)
    }

    // The build fills in the key. With a key in the file, an update check works in the app.
    @Test(arguments: ["Haven-Info.plist", "PortalMac-Info.plist"])
    func theFileOfAMacAppHasTheSettingsOfTheUpdateCheck(file: String) throws {
        var info = try Self.infoFile(file)

        #expect(info["SUPublicEDKey"] as? String == "$(UPDATE_PUBLIC_KEY)")
        #expect(info["SUEnableAutomaticChecks"] as? Bool == true)
        #expect(info["SUAllowsAutomaticUpdates"] as? Bool == false)
        #expect(info["SUScheduledCheckInterval"] as? Int == 3600)

        info["SUPublicEDKey"] = Self.release["SUPublicEDKey"]
        #expect(AppUpdates.obstacle(isDebugBuild: false, info: info) == nil)
    }
}
