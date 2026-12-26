import Foundation
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenLink
@testable import HavenWire

// Where a drop puts a dragged project in the sidebar of Portal for the Mac.
struct ProjectDropTests {
    private let api = UUID()
    private let admin = UUID()
    private let shop = UUID()

    private func id(_ name: String) -> SessionID {
        SessionID(name)!
    }

    private func session(_ name: String, in project: UUID) -> SessionSummary {
        SessionSummary(
            id: id(name),
            project: project,
            program: .claudeCode,
            command: [],
            folder: "/Users/someone",
            name: name,
            earlierNames: [],
            programCanChangeTheName: true,
            startedAt: Date(timeIntervalSince1970: 1_800_000_000),
            endedAt: nil,
            exitCode: nil,
            windows: 0
        )
    }

    // The sidebar:
    //
    //   api
    //       aaaaaaaa
    //       bbbbbbbb
    //       cccccccc
    //   admin
    //   shop
    //       dddddddd
    private func sidebar(ordersProjects: Bool = true) -> HavenSnapshot {
        let projects = [(api, ["aaaaaaaa", "bbbbbbbb", "cccccccc"]), (admin, []), (shop, ["dddddddd"])].map { project, sessions in
            let order = sessions.map(id)
            return Project(id: project, name: "", folder: "/", groups: [], sessionOrder: order, listOrder: order.map { .session($0) })
        }
        let sessions = ["aaaaaaaa", "bbbbbbbb", "cccccccc"].map { session($0, in: api) } + [session("dddddddd", in: shop)]
        var snapshot = HavenSnapshot()
        snapshot.apply(.welcome(LinkWelcome(haven: HavenInfo(id: UUID(), name: "Mac"), ordersProjects: ordersProjects ? true : nil)))
        snapshot.apply(.state(LinkState(projects: projects, sessions: sessions)))
        return snapshot
    }

    private func drop(_ dragged: UUID, on row: SidebarDrop.Row, at height: Double, of project: UUID, collapsed: Set<UUID> = [], in snapshot: HavenSnapshot) -> SidebarDrop? {
        snapshot.drop(of: .project(dragged), on: row, at: height, of: project, rows: snapshot.rows(of: project, collapsed: collapsed))
    }

    @Test func theTopHalfOfAProjectWithItsSessionsPutsTheDraggedProjectAboveIt() {
        let snapshot = sidebar()
        let above = SidebarDrop(mark: .lineOfAProject(.project(api), .above), move: .project(shop, before: api))

        #expect(drop(shop, on: .project(api), at: 0.9, of: api, in: snapshot) == above)
        #expect(drop(shop, on: .session(id("aaaaaaaa")), at: 0.9, of: api, in: snapshot) == above)
    }

    @Test func theBottomHalfPutsItBelowTheLastRowOfThatProject() {
        let snapshot = sidebar()
        let below = SidebarDrop(mark: .lineOfAProject(.session(id("cccccccc")), .below), move: .project(shop, before: admin))

        #expect(drop(shop, on: .session(id("bbbbbbbb")), at: 0.1, of: api, in: snapshot) == below)
        #expect(drop(shop, on: .session(id("cccccccc")), at: 0.9, of: api, in: snapshot) == below)
    }

    @Test func aProjectWithNoRowsBelowItHasTheTwoHalvesInItsOwnRow() {
        let snapshot = sidebar()

        #expect(drop(shop, on: .project(admin), at: 0.4, of: admin, in: snapshot) == SidebarDrop(mark: .lineOfAProject(.project(admin), .above), move: .project(shop, before: admin)))
        #expect(drop(api, on: .project(shop), at: 0.6, of: shop, collapsed: [shop], in: snapshot) == SidebarDrop(mark: .lineOfAProject(.project(shop), .below), move: .project(api, before: nil)))
    }

    @Test func theDraggedProjectDoesNotCountAsTheNextOne() {
        let snapshot = sidebar()

        #expect(drop(admin, on: .session(id("cccccccc")), at: 0.9, of: api, in: snapshot)?.move == .project(admin, before: shop))
    }

    @Test func theRowsOfTheDraggedProjectTakeNoDrop() {
        let snapshot = sidebar()

        #expect(drop(api, on: .project(api), at: 0.1, of: api, in: snapshot) == nil)
        #expect(drop(api, on: .session(id("cccccccc")), at: 0.9, of: api, in: snapshot) == nil)
    }

    @Test func aProjectThatIsGoneAndAHavenOfBeforeTheOrderTakeNoDrop() {
        #expect(drop(UUID(), on: .project(api), at: 0.1, of: api, in: sidebar()) == nil)
        #expect(drop(shop, on: .project(api), at: 0.1, of: api, in: sidebar(ordersProjects: false)) == nil)
    }

    @Test func theSidebarHasTheRowsOfEachProjectThatIsOpen() {
        let snapshot = sidebar()

        #expect(snapshot.sidebarRows(collapsed: [api]) == [.project(api), .project(admin), .project(shop), .session(id("dddddddd"))])
        #expect(snapshot.sidebarRows().count == 7)
    }

    @Test func theProjectsFollowANewOrderFromHaven() {
        var snapshot = sidebar()

        let changed = snapshot.apply(.projectOrderChanged(ProjectOrderChange(projects: [shop, api, admin])))

        #expect(changed)
        #expect(snapshot.projects.map(\.id) == [shop, api, admin])
        #expect(snapshot.sessions.count == 4)
    }
}
