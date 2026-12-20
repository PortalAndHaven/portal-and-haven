import Foundation
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenLink
@testable import HavenWire

// Where the key for a new terminal of Portal for the Mac starts its session.
struct NewTerminalPlaceTests {
    private typealias Place = NewTerminalPlace<String>

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let reviews = ProjectGroup(id: UUID(), name: "PR Reviews")
    private let home = Project(id: UUID(), name: "Home folder", folder: "/Users/someone", isHomeFolder: true)
    private let otherHome = Project(id: UUID(), name: "Home folder", folder: "/Users/other", isHomeFolder: true)

    private var shop: Project {
        Project(id: shopID, name: "Shop", folder: "/Users/someone/shop", groups: [reviews], sessionOrder: [])
    }

    private let shopID = UUID()

    private func session(_ id: String, in project: UUID, group: UUID? = nil, endedAt: Date? = nil) -> SessionSummary {
        SessionSummary(
            id: SessionID(id)!,
            project: project,
            program: .claudeCode,
            command: [],
            folder: "/Users/someone",
            name: id,
            earlierNames: [],
            programCanChangeTheName: true,
            startedAt: now,
            endedAt: endedAt,
            exitCode: nil,
            windows: 0,
            group: group
        )
    }

    private func snapshot(_ projects: [Project], _ sessions: [SessionSummary] = []) -> HavenSnapshot {
        var snapshot = HavenSnapshot()
        snapshot.apply(.state(LinkState(projects: projects, sessions: sessions)))
        return snapshot
    }

    private func shown(_ haven: String, _ id: String) -> (haven: String, session: SessionID) {
        (haven, SessionID(id)!)
    }

    @Test func theTerminalStartsInTheProjectOfTheSessionThatTheWindowShows() {
        let thisMac = snapshot([home, shop], [session("aaaaaaaa", in: shopID)])

        let place = Place.find(shown: shown("this Mac", "aaaaaaaa"), havens: [("this Mac", thisMac, true)])

        #expect(place == Place(haven: "this Mac", project: shopID, group: nil))
    }

    @Test func theTerminalStartsInTheGroupOfThatSession() {
        let thisMac = snapshot([home, shop], [session("aaaaaaaa", in: shopID, group: reviews.id)])

        let place = Place.find(shown: shown("this Mac", "aaaaaaaa"), havens: [("this Mac", thisMac, true)])

        #expect(place == Place(haven: "this Mac", project: shopID, group: reviews.id))
    }

    @Test func aSessionWhoseGroupIsGoneGivesItsProject() {
        let thisMac = snapshot([home, shop], [session("aaaaaaaa", in: shopID, group: UUID())])

        let place = Place.find(shown: shown("this Mac", "aaaaaaaa"), havens: [("this Mac", thisMac, true)])

        #expect(place == Place(haven: "this Mac", project: shopID, group: nil))
    }

    @Test func theTerminalStartsOnTheHavenOfThatSession() {
        let thisMac = snapshot([home])
        let macMini = snapshot([otherHome, shop], [session("aaaaaaaa", in: shopID)])

        let place = Place.find(shown: shown("Mac mini", "aaaaaaaa"), havens: [("this Mac", thisMac, true), ("Mac mini", macMini, true)])

        #expect(place == Place(haven: "Mac mini", project: shopID, group: nil))
    }

    @Test func anEndedSessionStillGivesItsProject() {
        let thisMac = snapshot([home, shop], [session("aaaaaaaa", in: shopID, endedAt: now)])

        let place = Place.find(shown: shown("this Mac", "aaaaaaaa"), havens: [("this Mac", thisMac, true)])

        #expect(place == Place(haven: "this Mac", project: shopID, group: nil))
    }

    @Test func withNoSessionInTheWindowTheTerminalStartsInTheHomeFolderOfTheHavenOnThisMac() {
        let thisMac = snapshot([shop, home], [session("aaaaaaaa", in: shopID)])
        let macMini = snapshot([otherHome])

        let place = Place.find(shown: nil, havens: [("this Mac", thisMac, true), ("Mac mini", macMini, true)])

        #expect(place == Place(haven: "this Mac", project: home.id, group: nil))
    }

    @Test func withNoHavenOnThisMacTheTerminalStartsInTheHomeFolderOfTheFirstConnectedHaven() {
        let thisMac = snapshot([home])
        let macMini = snapshot([otherHome])

        let place = Place.find(shown: nil, havens: [("this Mac", thisMac, false), ("Mac mini", macMini, true)])

        #expect(place == Place(haven: "Mac mini", project: otherHome.id, group: nil))
    }

    @Test func aSessionOfAHavenWithNoConnectionGivesTheHomeFolderOfAConnectedHaven() {
        let thisMac = snapshot([home])
        let macMini = snapshot([otherHome, shop], [session("aaaaaaaa", in: shopID)])

        let place = Place.find(shown: shown("Mac mini", "aaaaaaaa"), havens: [("this Mac", thisMac, true), ("Mac mini", macMini, false)])

        #expect(place == Place(haven: "this Mac", project: home.id, group: nil))
    }

    @Test func aSessionThatIsGoneGivesTheHomeFolder() {
        let thisMac = snapshot([home, shop])

        let place = Place.find(shown: shown("this Mac", "aaaaaaaa"), havens: [("this Mac", thisMac, true)])

        #expect(place == Place(haven: "this Mac", project: home.id, group: nil))
    }

    @Test func withNoConnectedHavenNoTerminalStarts() {
        let thisMac = snapshot([home, shop], [session("aaaaaaaa", in: shopID)])

        #expect(Place.find(shown: shown("this Mac", "aaaaaaaa"), havens: [("this Mac", thisMac, false)]) == nil)
        #expect(Place.find(shown: nil, havens: []) == nil)
    }
}
