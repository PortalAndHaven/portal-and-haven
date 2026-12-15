import Foundation
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenLink
@testable import HavenWire

// The order of the lists with groups, as Portal shows them.
struct GroupSnapshotTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let reviews = ProjectGroup(id: UUID(), name: "PR Reviews")
    private let ticket = ProjectGroup(id: UUID(), name: "TT-412")

    private func session(_ id: String, in project: UUID, at seconds: TimeInterval, group: UUID? = nil, name: String? = nil) -> SessionSummary {
        SessionSummary(
            id: SessionID(id)!,
            project: project,
            program: .claudeCode,
            command: [],
            folder: "/Users/someone",
            name: name ?? id,
            earlierNames: [],
            programCanChangeTheName: true,
            startedAt: now.addingTimeInterval(seconds),
            endedAt: nil,
            exitCode: nil,
            windows: 0,
            group: group
        )
    }

    private func snapshot(_ project: Project, _ sessions: [SessionSummary]) -> HavenSnapshot {
        var snapshot = HavenSnapshot()
        snapshot.apply(.state(LinkState(projects: [project], sessions: sessions)))
        return snapshot
    }

    private func names(_ sessions: [SessionSummary]) -> [String] {
        sessions.map(\.id.rawValue)
    }

    @Test func theSessionsOfTheGroupsComeFirstAndEachPlaceFollowsTheOrderOfTheProject() {
        let id = UUID()
        let project = Project(id: id, name: "Shop", folder: "/", groups: [reviews, ticket], sessionOrder: ["dddddddd", "aaaaaaaa", "cccccccc", "bbbbbbbb"].map { SessionID($0)! })
        let snapshot = snapshot(project, [
            session("aaaaaaaa", in: id, at: 0),
            session("bbbbbbbb", in: id, at: 1, group: ticket.id),
            session("cccccccc", in: id, at: 2, group: reviews.id),
            session("dddddddd", in: id, at: 3, group: reviews.id),
            session("eeeeeeee", in: id, at: 4),
        ])

        #expect(names(snapshot.listedSessions(of: id)) == ["dddddddd", "cccccccc", "bbbbbbbb", "aaaaaaaa", "eeeeeeee"])
        #expect(names(snapshot.listedSessions(of: id, group: reviews.id)) == ["dddddddd", "cccccccc"])
        #expect(names(snapshot.listedSessions(of: id, group: nil)) == ["aaaaaaaa", "eeeeeeee"])
        #expect(snapshot.knowsGroups)
    }

    @Test func aSessionWhoseGroupIsGoneIsDirectlyInItsProject() {
        let id = UUID()
        let project = Project(id: id, name: "Shop", folder: "/", groups: [], sessionOrder: [])
        let orphan = session("aaaaaaaa", in: id, at: 0, group: UUID())
        let snapshot = snapshot(project, [orphan])

        #expect(snapshot.group(of: orphan) == nil)
        #expect(names(snapshot.listedSessions(of: id, group: nil)) == ["aaaaaaaa"])
    }

    @Test func aHavenOfBeforeTheGroupsKeepsTheOrderOfTheStart() {
        let id = UUID()
        let snapshot = snapshot(Project(id: id, name: "Shop", folder: "/"), [
            session("bbbbbbbb", in: id, at: 1),
            session("aaaaaaaa", in: id, at: 0),
        ])

        #expect(!snapshot.knowsGroups)
        #expect(names(snapshot.listedSessions(of: id)) == ["aaaaaaaa", "bbbbbbbb"])
    }

    @Test func aCollapsedGroupShowsNoSessionInTheStepsOfTheSidebar() {
        let id = UUID()
        let project = Project(id: id, name: "Shop", folder: "/", groups: [reviews], sessionOrder: [])
        let snapshot = snapshot(project, [
            session("aaaaaaaa", in: id, at: 0, group: reviews.id),
            session("bbbbbbbb", in: id, at: 1),
        ])

        #expect(names(snapshot.sidebarSessions().compactMap(snapshot.session)) == ["aaaaaaaa", "bbbbbbbb"])
        #expect(snapshot.sidebarSessions(collapsed: [reviews.id]).map(\.rawValue) == ["bbbbbbbb"])
    }

    @Test func theSearchFindsASessionByTheNameOfItsGroup() {
        let id = UUID()
        let project = Project(id: id, name: "Shop", folder: "/", groups: [reviews], sessionOrder: [])
        let snapshot = snapshot(project, [
            session("aaaaaaaa", in: id, at: 0, group: reviews.id, name: "Fix the login"),
            session("bbbbbbbb", in: id, at: 1, name: "Release notes"),
        ])

        #expect(names(snapshot.listedSessions(of: id, matching: SessionSearch("reviews"))) == ["aaaaaaaa"])
    }

    @Test func theOrderPutsASessionOfTheListBeforeASessionThatIsNotInIt() {
        let first = session("aaaaaaaa", in: UUID(), at: 0)
        let later = session("bbbbbbbb", in: UUID(), at: 1)
        let latest = session("cccccccc", in: UUID(), at: 2)

        let sorted = SessionOrder.sorted([first, later, latest], by: [latest.id], id: \.id, startedAt: \.startedAt)

        #expect(names(sorted) == ["cccccccc", "aaaaaaaa", "bbbbbbbb"])
    }
}
