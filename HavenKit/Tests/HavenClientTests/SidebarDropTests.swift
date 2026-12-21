import Foundation
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenLink
@testable import HavenWire

// The rows of the sidebar of Portal for the Mac in the one order, and where a drop puts a
// dragged session or group.
struct SidebarDropTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let shop = UUID()
    private let reviews = ProjectGroup(id: UUID(), name: "PR Reviews")
    private let ticket = ProjectGroup(id: UUID(), name: "TT-412")

    private func id(_ name: String) -> SessionID {
        SessionID(name)!
    }

    private func item(_ name: String) -> ProjectItem {
        .session(id(name))
    }

    private func session(_ name: String, in project: UUID? = nil, group: UUID? = nil, endedAt: Date? = nil, title: String? = nil) -> SessionSummary {
        SessionSummary(
            id: id(name),
            project: project ?? shop,
            program: .claudeCode,
            command: [],
            folder: "/Users/someone",
            name: title ?? name,
            earlierNames: [],
            programCanChangeTheName: true,
            startedAt: now,
            endedAt: endedAt,
            exitCode: endedAt == nil ? nil : 0,
            windows: 0,
            group: group
        )
    }

    private func snapshot(_ projects: [Project], _ sessions: [SessionSummary]) -> HavenSnapshot {
        var snapshot = HavenSnapshot()
        snapshot.apply(.state(LinkState(projects: projects, sessions: sessions)))
        return snapshot
    }

    // The sidebar of the drawings, with one session above the first group:
    //
    //   bbbbbbbb
    //   PR Reviews
    //       cccccccc
    //       dddddddd
    //   aaaaaaaa
    //   TT-412
    //       eeeeeeee
    private var order: [ProjectItem] {
        [item("bbbbbbbb"), .group(reviews.id), item("cccccccc"), item("dddddddd"), item("aaaaaaaa"), .group(ticket.id), item("eeeeeeee")]
    }

    private var sessions: [SessionSummary] {
        [
            session("aaaaaaaa"),
            session("bbbbbbbb"),
            session("cccccccc", group: reviews.id),
            session("dddddddd", group: reviews.id),
            session("eeeeeeee", group: ticket.id),
        ]
    }

    private func sidebar(order: [ProjectItem]? = nil, keepsOneOrder: Bool = true) -> HavenSnapshot {
        let order = order ?? self.order
        let project = Project(id: shop, name: "Shop", folder: "/", groups: [reviews, ticket], sessionOrder: order.compactMap(\.session), listOrder: keepsOneOrder ? order : nil)
        return snapshot([project], sessions)
    }

    // The name of a group, and the id of a session. A session below its group has two spaces.
    private func names(_ rows: [ListedRow]) -> [String] {
        rows.map { row in
            switch row {
            case .group(let group): group.name
            case .session(let session, let group): (group == nil ? "" : "  ") + session.id.rawValue
            }
        }
    }

    private func drop(_ dragged: ProjectItem, on row: SidebarDrop.Row, at height: Double, in snapshot: HavenSnapshot, collapsed: Set<UUID> = []) -> SidebarDrop? {
        snapshot.drop(of: dragged, on: row, at: height, of: shop, rows: snapshot.rows(of: shop, collapsed: collapsed))
    }

    private func moved(_ name: String, group: UUID? = nil, before: String? = nil, beforeGroup: UUID? = nil) -> SidebarDrop.Move {
        .session(id(name), project: shop, group: group, before: before.map(id), beforeGroup: beforeGroup)
    }

    // MARK: - The rows

    @Test func theRowsFollowTheOneOrderWithTheSessionsOfAGroupBelowTheirGroup() {
        let snapshot = sidebar()

        #expect(names(snapshot.rows(of: shop)) == ["bbbbbbbb", "PR Reviews", "  cccccccc", "  dddddddd", "aaaaaaaa", "TT-412", "  eeeeeeee"])
        #expect(snapshot.listedSessions(of: shop).map(\.id.rawValue) == ["bbbbbbbb", "cccccccc", "dddddddd", "aaaaaaaa", "eeeeeeee"])
        #expect(snapshot.sidebarSessions().map(\.rawValue) == ["bbbbbbbb", "cccccccc", "dddddddd", "aaaaaaaa", "eeeeeeee"])
    }

    @Test func aHavenOfBeforeTheOneOrderShowsItsGroupsFirst() {
        let snapshot = sidebar(keepsOneOrder: false)

        #expect(names(snapshot.rows(of: shop)) == ["PR Reviews", "  cccccccc", "  dddddddd", "TT-412", "  eeeeeeee", "bbbbbbbb", "aaaaaaaa"])
        #expect(snapshot.sidebarSessions().map(\.rawValue) == ["cccccccc", "dddddddd", "eeeeeeee", "bbbbbbbb", "aaaaaaaa"])
    }

    @Test func aCollapsedGroupShowsOnlyItsRowAndACollapsedProjectShowsNoRow() {
        let snapshot = sidebar()

        #expect(names(snapshot.rows(of: shop, collapsed: [reviews.id])) == ["bbbbbbbb", "PR Reviews", "aaaaaaaa", "TT-412", "  eeeeeeee"])
        #expect(snapshot.sidebarSessions(collapsed: [reviews.id]).map(\.rawValue) == ["bbbbbbbb", "aaaaaaaa", "eeeeeeee"])
        #expect(snapshot.rows(of: shop, collapsed: [shop]).isEmpty)
        #expect(snapshot.sidebarSessions(collapsed: [shop]).isEmpty)
    }

    @Test func theKeysForTheNextSessionFollowTheRows() {
        let snapshot = sidebar()

        #expect(snapshot.sidebarSession(.next, from: id("bbbbbbbb")) == id("cccccccc"))
        #expect(snapshot.sidebarSession(.next, from: id("dddddddd")) == id("aaaaaaaa"))
        #expect(snapshot.sidebarSession(.previous, from: id("eeeeeeee")) == id("aaaaaaaa"))
        #expect(snapshot.sidebarSession(.next, from: id("eeeeeeee")) == id("bbbbbbbb"))
    }

    @Test func aSearchShowsEachFoundSessionAndOnlyTheGroupsWithSuchASession() {
        let project = Project(id: shop, name: "Shop", folder: "/", groups: [reviews, ticket], sessionOrder: order.compactMap(\.session), listOrder: order)
        let snapshot = snapshot([project], [
            session("aaaaaaaa", title: "Refund emails"),
            session("bbbbbbbb", title: "Checkout"),
            session("cccccccc", group: reviews.id, title: "Refund flow"),
            session("dddddddd", group: reviews.id, title: "Retry"),
            session("eeeeeeee", group: ticket.id, title: "Tax"),
        ])
        let search = SessionSearch("refund")

        #expect(names(snapshot.rows(of: shop, collapsed: [shop, reviews.id], matching: search)) == ["PR Reviews", "  cccccccc", "aaaaaaaa"])
        #expect(snapshot.sessions(matching: search).map(\.id.rawValue) == ["cccccccc", "aaaaaaaa"])
    }

    @Test func theBlocksOfTheOverviewFollowTheOneOrder() {
        let snapshot = sidebar()

        #expect(snapshot.overviewBlocks.others.map(\.id.rawValue) == ["bbbbbbbb", "cccccccc", "dddddddd", "aaaaaaaa", "eeeeeeee"])
    }

    // MARK: - The drop of a session

    @Test func theRowOfAProjectTakesASessionIntoTheProject() {
        let snapshot = sidebar()

        let drop = drop(item("cccccccc"), on: .project(shop), at: 0.5, in: snapshot)

        #expect(drop == SidebarDrop(mark: .frame(.project(shop)), move: moved("cccccccc")))
    }

    @Test func theRowOfAGroupTakesASessionIntoTheGroup() {
        let snapshot = sidebar()

        #expect(drop(item("aaaaaaaa"), on: .group(reviews.id), at: 0.5, in: snapshot) == SidebarDrop(mark: .frame(.group(reviews.id)), move: moved("aaaaaaaa", group: reviews.id)))
        #expect(drop(item("aaaaaaaa"), on: .group(reviews.id), at: 0.9, in: snapshot)?.mark == .frame(.group(reviews.id)))
    }

    @Test func theRowOfASessionTakesASessionAboveIt() {
        let snapshot = sidebar()

        #expect(drop(item("eeeeeeee"), on: .session(id("aaaaaaaa")), at: 0.9, in: snapshot)
            == SidebarDrop(mark: .line(.session(id("aaaaaaaa")), .above, isAtTheTopLevel: true), move: moved("eeeeeeee", before: "aaaaaaaa")))
        #expect(drop(item("aaaaaaaa"), on: .session(id("dddddddd")), at: 0.2, in: snapshot)
            == SidebarDrop(mark: .line(.session(id("dddddddd")), .above, isAtTheTopLevel: false), move: moved("aaaaaaaa", group: reviews.id, before: "dddddddd")))
        #expect(drop(item("aaaaaaaa"), on: .session(id("cccccccc")), at: 0.9, in: snapshot)?.move == moved("aaaaaaaa", group: reviews.id, before: "cccccccc"))
    }

    @Test func theTopPartOfTheRowOfAGroupPutsASessionAboveTheGroup() {
        let snapshot = sidebar()

        let drop = drop(item("eeeeeeee"), on: .group(reviews.id), at: 0.2, in: snapshot)

        #expect(drop == SidebarDrop(mark: .line(.group(reviews.id), .above, isAtTheTopLevel: true), move: moved("eeeeeeee", beforeGroup: reviews.id)))
    }

    @Test func theBottomHalfOfTheLastSessionOfAGroupPutsASessionBelowTheGroup() {
        let snapshot = sidebar()

        #expect(drop(item("bbbbbbbb"), on: .session(id("dddddddd")), at: 0.7, in: snapshot)
            == SidebarDrop(mark: .line(.session(id("dddddddd")), .below, isAtTheTopLevel: true), move: moved("bbbbbbbb", before: "aaaaaaaa")))
        #expect(drop(item("bbbbbbbb"), on: .session(id("eeeeeeee")), at: 0.7, in: snapshot)
            == SidebarDrop(mark: .line(.session(id("eeeeeeee")), .below, isAtTheTopLevel: true), move: moved("bbbbbbbb")))
        #expect(drop(item("bbbbbbbb"), on: .session(id("dddddddd")), at: 0.4, in: snapshot)?.move == moved("bbbbbbbb", group: reviews.id, before: "dddddddd"))
    }

    @Test func theSessionBelowAGroupDoesNotCountAsTheNextItemWhenItIsTheDraggedOne() {
        let snapshot = sidebar()

        let drop = drop(item("aaaaaaaa"), on: .session(id("dddddddd")), at: 0.7, in: snapshot)

        #expect(drop?.move == moved("aaaaaaaa", beforeGroup: ticket.id))
    }

    @Test func theBottomPartOfTheRowOfAGroupWithNoSessionRowsPutsASessionBelowTheGroup() {
        let snapshot = sidebar()

        #expect(drop(item("bbbbbbbb"), on: .group(reviews.id), at: 0.9, in: snapshot, collapsed: [reviews.id])
            == SidebarDrop(mark: .line(.group(reviews.id), .below, isAtTheTopLevel: true), move: moved("bbbbbbbb", before: "aaaaaaaa")))
        #expect(drop(item("bbbbbbbb"), on: .group(ticket.id), at: 0.9, in: snapshot, collapsed: [ticket.id])?.move == moved("bbbbbbbb"))
        #expect(drop(item("bbbbbbbb"), on: .group(reviews.id), at: 0.5, in: snapshot, collapsed: [reviews.id])?.mark == .frame(.group(reviews.id)))
    }

    @Test func aHavenOfBeforeTheOneOrderKeepsTheThreeRulesOfASession() {
        let snapshot = sidebar(keepsOneOrder: false)

        #expect(drop(item("aaaaaaaa"), on: .group(reviews.id), at: 0.1, in: snapshot) == SidebarDrop(mark: .frame(.group(reviews.id)), move: moved("aaaaaaaa", group: reviews.id)))
        #expect(drop(item("aaaaaaaa"), on: .group(reviews.id), at: 0.9, in: snapshot, collapsed: [reviews.id])?.mark == .frame(.group(reviews.id)))
        #expect(drop(item("aaaaaaaa"), on: .session(id("dddddddd")), at: 0.9, in: snapshot)?.move == moved("aaaaaaaa", group: reviews.id, before: "dddddddd"))
        #expect(drop(item("cccccccc"), on: .project(shop), at: 0.5, in: snapshot)?.move == moved("cccccccc"))
    }

    @Test func aHavenOfBeforeTheGroupsTakesNoDrop() {
        let snapshot = snapshot([Project(id: shop, name: "Shop", folder: "/")], [session("aaaaaaaa"), session("bbbbbbbb")])

        #expect(drop(item("aaaaaaaa"), on: .session(id("bbbbbbbb")), at: 0.5, in: snapshot) == nil)
        #expect(drop(item("aaaaaaaa"), on: .project(shop), at: 0.5, in: snapshot) == nil)
    }

    @Test func aSessionGoesToADifferentProjectOfItsHaven() {
        let other = UUID()
        let first = Project(id: shop, name: "Shop", folder: "/", groups: [], sessionOrder: [id("aaaaaaaa")], listOrder: [item("aaaaaaaa")])
        let second = Project(id: other, name: "Admin", folder: "/admin", groups: [], sessionOrder: [id("bbbbbbbb")], listOrder: [item("bbbbbbbb")])
        let snapshot = snapshot([first, second], [session("aaaaaaaa"), session("bbbbbbbb", in: other)])

        let drop = snapshot.drop(of: item("aaaaaaaa"), on: .session(id("bbbbbbbb")), at: 0.5, of: other, rows: snapshot.rows(of: other))

        #expect(drop?.move == .session(id("aaaaaaaa"), project: other, group: nil, before: id("bbbbbbbb"), beforeGroup: nil))
    }

    // MARK: - The drop of a group

    @Test func aGroupGoesAboveTheItemInItsTopHalfAndBelowTheItemInItsBottomHalf() {
        let snapshot = sidebar()

        #expect(drop(.group(ticket.id), on: .session(id("bbbbbbbb")), at: 0.3, in: snapshot)
            == SidebarDrop(mark: .line(.session(id("bbbbbbbb")), .above, isAtTheTopLevel: true), move: .group(ticket.id, before: item("bbbbbbbb"))))
        #expect(drop(.group(ticket.id), on: .session(id("bbbbbbbb")), at: 0.7, in: snapshot)
            == SidebarDrop(mark: .line(.session(id("bbbbbbbb")), .below, isAtTheTopLevel: true), move: .group(ticket.id, before: .group(reviews.id))))
        #expect(drop(.group(reviews.id), on: .session(id("aaaaaaaa")), at: 0.3, in: snapshot)
            == SidebarDrop(mark: .line(.session(id("aaaaaaaa")), .above, isAtTheTopLevel: true), move: .group(reviews.id, before: item("aaaaaaaa"))))
    }

    @Test func theRowsOfAnOpenGroupTakeADraggedGroupAboveOrBelowThatGroup() {
        let snapshot = sidebar()

        // "PR Reviews" has three rows. The middle of its second row is the middle of the item.
        #expect(drop(.group(ticket.id), on: .group(reviews.id), at: 0.9, in: snapshot)
            == SidebarDrop(mark: .line(.group(reviews.id), .above, isAtTheTopLevel: true), move: .group(ticket.id, before: .group(reviews.id))))
        #expect(drop(.group(ticket.id), on: .session(id("cccccccc")), at: 0.4, in: snapshot)?.move == .group(ticket.id, before: .group(reviews.id)))
        #expect(drop(.group(ticket.id), on: .session(id("cccccccc")), at: 0.6, in: snapshot)
            == SidebarDrop(mark: .line(.session(id("dddddddd")), .below, isAtTheTopLevel: true), move: .group(ticket.id, before: item("aaaaaaaa"))))
        #expect(drop(.group(ticket.id), on: .session(id("dddddddd")), at: 0.1, in: snapshot)?.move == .group(ticket.id, before: item("aaaaaaaa")))
    }

    @Test func aGroupGoesToTheEndOfItsProject() {
        let snapshot = sidebar()

        #expect(drop(.group(reviews.id), on: .session(id("eeeeeeee")), at: 0.5, in: snapshot)
            == SidebarDrop(mark: .line(.session(id("eeeeeeee")), .below, isAtTheTopLevel: true), move: .group(reviews.id, before: nil)))
        #expect(drop(.group(reviews.id), on: .group(ticket.id), at: 0.9, in: snapshot, collapsed: [ticket.id])
            == SidebarDrop(mark: .line(.group(ticket.id), .below, isAtTheTopLevel: true), move: .group(reviews.id, before: nil)))
    }

    @Test func theDraggedGroupDoesNotCountAsTheNextItem() {
        let snapshot = sidebar()

        let drop = drop(.group(reviews.id), on: .session(id("bbbbbbbb")), at: 0.7, in: snapshot)

        #expect(drop?.move == .group(reviews.id, before: item("aaaaaaaa")))
    }

    @Test func theRowsOfTheDraggedGroupAndTheRowOfTheProjectTakeNoGroup() {
        let snapshot = sidebar()

        #expect(drop(.group(reviews.id), on: .group(reviews.id), at: 0.5, in: snapshot) == nil)
        #expect(drop(.group(reviews.id), on: .session(id("cccccccc")), at: 0.5, in: snapshot) == nil)
        #expect(drop(.group(reviews.id), on: .project(shop), at: 0.5, in: snapshot) == nil)
    }

    @Test func aGroupStaysInItsOwnProject() {
        let other = UUID()
        let first = Project(id: shop, name: "Shop", folder: "/", groups: [reviews], sessionOrder: [], listOrder: [.group(reviews.id)])
        let second = Project(id: other, name: "Admin", folder: "/admin", groups: [ticket], sessionOrder: [id("bbbbbbbb")], listOrder: [.group(ticket.id), item("bbbbbbbb")])
        let snapshot = snapshot([first, second], [session("bbbbbbbb", in: other)])
        let rows = snapshot.rows(of: other)

        #expect(snapshot.drop(of: .group(reviews.id), on: .session(id("bbbbbbbb")), at: 0.2, of: other, rows: rows) == nil)
        #expect(snapshot.drop(of: .group(reviews.id), on: .group(ticket.id), at: 0.2, of: other, rows: rows) == nil)
    }

    @Test func aHavenOfBeforeTheOneOrderTakesNoDropOfAGroup() {
        let snapshot = sidebar(keepsOneOrder: false)

        #expect(drop(.group(ticket.id), on: .session(id("bbbbbbbb")), at: 0.3, in: snapshot) == nil)
        #expect(drop(.group(ticket.id), on: .group(reviews.id), at: 0.3, in: snapshot) == nil)
    }

    // MARK: - "New group…" of the menu "Move to"

    @Test func aNewGroupTakesThePlaceOfASessionThatIsDirectlyInItsProject() {
        let other = UUID()
        let project = Project(id: shop, name: "Shop", folder: "/", groups: [reviews, ticket], sessionOrder: order.compactMap(\.session), listOrder: order)
        let snapshot = snapshot([project, Project(id: other, name: "Admin", folder: "/admin", groups: [], sessionOrder: [], listOrder: [])], sessions)

        #expect(snapshot.placeOfANewGroup(for: id("aaaaaaaa"), in: shop) == item("aaaaaaaa"))
        #expect(snapshot.placeOfANewGroup(for: id("cccccccc"), in: shop) == nil)
        #expect(snapshot.placeOfANewGroup(for: id("aaaaaaaa"), in: other) == nil)
    }
}
