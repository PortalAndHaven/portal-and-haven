import Foundation
import Testing
@testable import HavenCore

struct AppUpdatesTests {
    // The values of a release build. The key is a sample and no key of a real release.
    private static var release: [String: Any] {
        [
            "SUPublicEDKey": "h1Yk3vY0eJ8t2bWcQmZ5x7uN4pLrA6sD9fGgHjKlMnE=",
            "SUFeedURL": "https://github.com/PortalAndHaven/portal-and-haven/releases/latest/download/haven-appcast.xml",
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
        ("Haven-Info.plist", "https://github.com/PortalAndHaven/portal-and-haven/releases/latest/download/haven-appcast.xml"),
        ("PortalMac-Info.plist", "https://github.com/PortalAndHaven/portal-and-haven/releases/latest/download/portal-appcast.xml"),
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
        #expect(info["SUScheduledCheckInterval"] as? Int == 3600)

        info["SUPublicEDKey"] = Self.release["SUPublicEDKey"]
        #expect(AppUpdates.obstacle(isDebugBuild: false, info: info) == nil)
    }

    // The app permits the automatic install, and the switch is off until the user turns it on.
    @Test(arguments: ["Haven-Info.plist", "PortalMac-Info.plist"])
    func theFileOfAMacAppPermitsTheAutomaticInstallAndStartsWithItOff(file: String) throws {
        let info = try Self.infoFile(file)

        #expect(info["SUAllowsAutomaticUpdates"] as? Bool == true)
        #expect(info["SUAutomaticallyUpdate"] as? Bool == false)
        #expect(!AppUpdates.installsAutomaticallyAtFirst(info: info))
        #expect(AppUpdates.canInstallAutomatically(checksAutomatically: true, info: info))
    }

    @Test func theSwitchOfTheAutomaticInstallStartsWithTheValueOfTheApp() {
        #expect(!AppUpdates.installsAutomaticallyAtFirst(info: Self.release))
        #expect(AppUpdates.installsAutomaticallyAtFirst(info: Self.release { $0["SUAutomaticallyUpdate"] = true }))
    }

    @Test func theAutomaticInstallNeedsTheAutomaticCheckAndAnAppThatPermitsIt() {
        #expect(AppUpdates.canInstallAutomatically(checksAutomatically: true, info: Self.release))
        #expect(!AppUpdates.canInstallAutomatically(checksAutomatically: false, info: Self.release))
        #expect(!AppUpdates.canInstallAutomatically(checksAutomatically: true, info: Self.release { $0["SUAllowsAutomaticUpdates"] = false }))
    }

    @Test func theQuestionComesOnlyForAUserWhoTurnedOnTheAutomaticInstall() {
        #expect(AppUpdates.asksAboutADownloadedUpdate(installsAutomatically: true))
        #expect(!AppUpdates.asksAboutADownloadedUpdate(installsAutomatically: false))
    }

    @Test func theQuestionComesAgainAfterOneHour() {
        #expect(AppUpdates.timeUntilTheQuestionComesAgain == 3600)
    }

    @Test func theQuestionOfHavenSaysThatTheSessionsKeepRunning() {
        let question = AppUpdates.readyQuestion(for: .haven, appName: "Haven", version: "1.0.1")

        #expect(question.title == "A new version of Haven")
        #expect(question.message == "Haven 1.0.1 is ready to install. Your sessions keep running while Haven restarts.")
        #expect(question.whatsNew == "What's new in 1.0.1")
    }

    @Test func theQuestionOfPortalSaysThatPortalClosesForAMoment() {
        let question = AppUpdates.readyQuestion(for: .portal(havenName: "Haven"), appName: "Portal", version: "1.0.1")

        #expect(question.title == "A new version of Portal")
        #expect(question.message == "Portal 1.0.1 is ready to install. Portal closes for a moment, and your sessions keep running in Haven.")
        #expect(question.whatsNew == "What's new in 1.0.1")
    }

    @Test func onlyAnAppWithNoDockIconShowsAWaitingUpdateItself() {
        #expect(AppUpdates.showsAWaitingUpdateItself(hasDockIcon: false))
        #expect(!AppUpdates.showsAWaitingUpdateItself(hasDockIcon: true))
    }

    @Test func anAppWithNoDockIconKeepsTheUpdateWindowClosedWhenItWouldOpenBehindOtherWindows() {
        #expect(!AppUpdates.sparkleOpensItsWindowByItself(hasDockIcon: false, theWindowComesInFront: false))
        #expect(AppUpdates.sparkleOpensItsWindowByItself(hasDockIcon: false, theWindowComesInFront: true))
    }

    @Test(arguments: [true, false])
    func anAppWithADockIconLeavesTheUpdateWindowToSparkle(inFront: Bool) {
        #expect(AppUpdates.sparkleOpensItsWindowByItself(hasDockIcon: true, theWindowComesInFront: inFront))
    }

    @Test func theBoxAboutAWaitingUpdateHasTheTextsOfTheDrawing() {
        let update = AppUpdates.waitingUpdate(appName: "Haven", version: "1.0.1")

        #expect(update.title == "Haven 1.0.1 is available")
        #expect(update.message == "Your sessions keep running while Haven restarts.")
        #expect(update.button == "Update…")
        #expect(update.iconLabel == "Haven, update available")
    }

    @Test func theBoxAndTheQuestionSayTheSameAboutTheSessions() {
        let update = AppUpdates.waitingUpdate(appName: "Haven Dev", version: "1.0.1")
        let question = AppUpdates.readyQuestion(for: .haven, appName: "Haven Dev", version: "1.0.1")

        #expect(question.message.hasSuffix(update.message))
    }

    @Test func theLinkOfTheQuestionOpensTheReleaseOfThatVersion() {
        let question = AppUpdates.readyQuestion(for: .haven, appName: "Haven", version: "0.0.3")

        #expect(question.releaseNotes?.absoluteString == "https://github.com/PortalAndHaven/portal-and-haven/releases/tag/v0.0.3")
        #expect(AppUpdates.readyQuestion(for: .haven, appName: "Haven", version: "1.0 beta").releaseNotes?.absoluteString == "https://github.com/PortalAndHaven/portal-and-haven/releases/tag/v1.0%20beta")
    }
}
