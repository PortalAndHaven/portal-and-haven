import Foundation
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenLink
@testable import HavenWire

// The top level of a project in the one order, as Portal reads it from a Haven.
struct OneOrderSnapshotTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let reviews = ProjectGroup(id: UUID(), name: "PR Reviews")
    private let ticket = ProjectGroup(id: UUID(), name: "TT-412")

    private func session(_ id: String, in project: UUID, at seconds: TimeInterval, group: UUID? = nil, endedAt: Date? = nil) -> SessionSummary {
        SessionSummary(
            id: SessionID(id)!,
            project: project,
            program: .claudeCode,
            command: [],
            folder: "/Users/someone",
            name: id,
            earlierNames: [],
            programCanChangeTheName: true,
            startedAt: now.addingTimeInterval(seconds),
            endedAt: endedAt,
            exitCode: endedAt == nil ? nil : 0,
            windows: 0,
            group: group
        )
    }

    private func snapshot(_ project: Project, _ sessions: [SessionSummary]) -> HavenSnapshot {
        var snapshot = HavenSnapshot()
        snapshot.apply(.state(LinkState(projects: [project], sessions: sessions)))
        return snapshot
    }

    private func item(_ name: String) -> ProjectItem {
        .session(SessionID(name)!)
    }

    // The name of a group, and the id of a session.
    private func rows(_ items: [TopLevelItem]) -> [String] {
        items.map { item in
            switch item {
            case .group(let group): group.name
            case .session(let session): session.id.rawValue
            }
        }
    }

    @Test func theTopLevelFollowsTheOneOrderOfTheProject() {
        let id = UUID()
        let order: [ProjectItem] = [item("bbbbbbbb"), .group(ticket.id), item("cccccccc"), item("aaaaaaaa"), .group(reviews.id)]
        let project = Project(id: id, name: "Shop", folder: "/", groups: [reviews, ticket], sessionOrder: order.compactMap(\.session), listOrder: order)
        let snapshot = snapshot(project, [
            session("aaaaaaaa", in: id, at: 0),
            session("bbbbbbbb", in: id, at: 1),
            session("cccccccc", in: id, at: 2, group: ticket.id),
        ])

        #expect(rows(snapshot.topLevel(of: id)) == ["bbbbbbbb", "TT-412", "aaaaaaaa", "PR Reviews"])
        #expect(snapshot.topLevel(of: id).map(\.id) == [item("bbbbbbbb"), .group(ticket.id), item("aaaaaaaa"), .group(reviews.id)])
        #expect(snapshot.listedSessions(of: id, group: ticket.id).map(\.id.rawValue) == ["cccccccc"])
        #expect(snapshot.listedSessions(of: id, group: nil).map(\.id.rawValue) == ["bbbbbbbb", "aaaaaaaa"])
        #expect(snapshot.keepsOneOrder)
    }

    @Test func aHavenOfBeforeTheOneOrderShowsItsGroupsFirstAndThenItsSessions() {
        let id = UUID()
        let project = Project(id: id, name: "Shop", folder: "/", groups: [reviews, ticket], sessionOrder: ["bbbbbbbb", "cccccccc", "aaaaaaaa"].map { SessionID($0)! })
        let snapshot = snapshot(project, [
            session("aaaaaaaa", in: id, at: 0),
            session("bbbbbbbb", in: id, at: 1),
            session("cccccccc", in: id, at: 2, group: ticket.id),
            session("dddddddd", in: id, at: 3),
        ])

        #expect(rows(snapshot.topLevel(of: id)) == ["PR Reviews", "TT-412", "bbbbbbbb", "aaaaaaaa", "dddddddd"])
        #expect(!snapshot.keepsOneOrder)
        #expect(snapshot.knowsGroups)
    }

    @Test func aHavenOfBeforeTheGroupsShowsItsSessionsInTheOrderOfTheirStart() {
        let id = UUID()
        let project = Project(id: id, name: "Shop", folder: "/")
        let snapshot = snapshot(project, [session("bbbbbbbb", in: id, at: 1), session("aaaaaaaa", in: id, at: 0)])

        #expect(rows(snapshot.topLevel(of: id)) == ["aaaaaaaa", "bbbbbbbb"])
        #expect(!snapshot.keepsOneOrder)
    }

    @Test func aGroupThatTheOrderDoesNotHaveComesFirstAndSuchASessionComesLast() {
        let id = UUID()
        let project = Project(id: id, name: "Shop", folder: "/", groups: [reviews, ticket], sessionOrder: [SessionID("bbbbbbbb")!], listOrder: [item("bbbbbbbb"), .group(ticket.id)])
        let snapshot = snapshot(project, [
            session("aaaaaaaa", in: id, at: 5),
            session("bbbbbbbb", in: id, at: 1),
            session("cccccccc", in: id, at: 2),
        ])

        #expect(rows(snapshot.topLevel(of: id)) == ["PR Reviews", "bbbbbbbb", "TT-412", "cccccccc", "aaaaaaaa"])
    }

    @Test func theTopLevelHasASessionWhoseGroupIsGoneAndNoSessionThatLeftTheSidebar() {
        let id = UUID()
        let order: [ProjectItem] = [item("aaaaaaaa"), .group(reviews.id), item("bbbbbbbb"), item("cccccccc")]
        let project = Project(id: id, name: "Shop", folder: "/", groups: [reviews], sessionOrder: order.compactMap(\.session), listOrder: order)
        let snapshot = snapshot(project, [
            session("aaaaaaaa", in: id, at: 0, group: UUID()),
            session("bbbbbbbb", in: id, at: 1, endedAt: now.addingTimeInterval(60)),
            session("cccccccc", in: id, at: 2),
        ])

        #expect(rows(snapshot.topLevel(of: id)) == ["aaaaaaaa", "PR Reviews", "cccccccc"])
    }

    @Test func anOrderWithAnItemTwoTimesUsesItsFirstPlace() {
        let id = UUID()
        let order: [ProjectItem] = [.group(reviews.id), item("aaaaaaaa"), .group(reviews.id), item("bbbbbbbb")]
        let project = Project(id: id, name: "Shop", folder: "/", groups: [reviews], sessionOrder: order.compactMap(\.session), listOrder: order)
        let snapshot = snapshot(project, [session("aaaaaaaa", in: id, at: 0), session("bbbbbbbb", in: id, at: 1)])

        #expect(rows(snapshot.topLevel(of: id)) == ["PR Reviews", "aaaaaaaa", "bbbbbbbb"])
    }

    @Test func theGroupsOfAMenuHaveTheOneOrderOfTheLists() {
        let id = UUID()
        let order: [ProjectItem] = [item("aaaaaaaa"), .group(ticket.id), item("bbbbbbbb"), .group(reviews.id)]
        let project = Project(id: id, name: "Shop", folder: "/", groups: [reviews, ticket], sessionOrder: order.compactMap(\.session), listOrder: order)
        let snapshot = snapshot(project, [session("aaaaaaaa", in: id, at: 0), session("bbbbbbbb", in: id, at: 1, group: reviews.id)])

        #expect(snapshot.groups(of: id).map(\.name) == ["TT-412", "PR Reviews"])
    }

    @Test func theGroupsOfAMenuKeepTheOrderOfAHavenOfBeforeTheOneOrder() {
        let id = UUID()
        let project = Project(id: id, name: "Shop", folder: "/", groups: [reviews, ticket], sessionOrder: [SessionID("aaaaaaaa")!])
        let snapshot = snapshot(project, [session("aaaaaaaa", in: id, at: 0)])

        #expect(snapshot.groups(of: id).map(\.name) == ["PR Reviews", "TT-412"])
        #expect(snapshot.groups(of: UUID()).isEmpty)
    }
}
