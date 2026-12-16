import Foundation
import Testing
@testable import HavenClient
@testable import HavenLink

// The rule for the screen "Connect Portal to your Mac" of Portal for the Mac.
struct FirstStartTests {
    private static let notRunning = HavenConnection.Status.offline(HavenConnection.notRunning)
    private static let connected = HavenConnection.Status.connected(HavenInfo(id: UUID(), name: "MacBook Pro"))

    @Test func aStartShowsNothingWhilePortalConnects() {
        var firstStart = FirstStart(hadAHaven: false)

        firstStart.took(.connecting)

        #expect(!firstStart.shows(pairedHavens: 0))
    }

    @Test func aMacWithNoHavenShowsTheScreen() {
        var firstStart = FirstStart(hadAHaven: false)

        firstStart.took(.connecting)
        firstStart.took(Self.notRunning)

        #expect(firstStart.shows(pairedHavens: 0))
    }

    @Test func aNewTryKeepsTheScreenUntilItsResult() {
        var firstStart = FirstStart(hadAHaven: false)
        firstStart.took(Self.notRunning)

        firstStart.took(.connecting)
        let duringTheTry = firstStart.shows(pairedHavens: 0)
        firstStart.took(Self.notRunning)

        #expect(duringTheTry)
        #expect(firstStart.shows(pairedHavens: 0))
    }

    @Test func aHavenThatAnswersEndsTheScreenForGood() {
        var firstStart = FirstStart(hadAHaven: false)
        firstStart.took(Self.notRunning)

        firstStart.took(Self.connected)
        let whileConnected = firstStart.shows(pairedHavens: 0)
        firstStart.took(.offline("Haven closed the connection."))

        #expect(!whileConnected)
        #expect(firstStart.hadAHaven)
        #expect(!firstStart.shows(pairedHavens: 0))
    }

    @Test func aUserWhoOnlyQuitHavenSeesTheWindow() {
        var firstStart = FirstStart(hadAHaven: true)

        firstStart.took(Self.notRunning)

        #expect(!firstStart.shows(pairedHavens: 0))
    }

    @Test func aPairedHavenEndsTheScreen() {
        var firstStart = FirstStart(hadAHaven: false)

        firstStart.took(Self.notRunning)

        #expect(!firstStart.shows(pairedHavens: 1))
        #expect(!firstStart.hadAHaven)
    }

    @Test func aHavenThatRefusesPortalIsThere() {
        var firstStart = FirstStart(hadAHaven: false)
        firstStart.took(Self.notRunning)

        firstStart.took(.refused("Haven only accepts apps from its own developer."))

        #expect(!firstStart.shows(pairedHavens: 0))
        #expect(!firstStart.hadAHaven)
    }
}
