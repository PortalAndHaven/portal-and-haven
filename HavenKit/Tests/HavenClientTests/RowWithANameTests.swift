import Foundation
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenLink
@testable import HavenWire

// Which row of the sidebar can show its name as a field.
struct RowWithANameTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let reviews = ProjectGroup(id: UUID(), name: "PR Reviews")

    private func session(_ id: String, in project: UUID, ended: Bool = false) -> SessionSummary {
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
            endedAt: ended ? now.addingTimeInterval(60) : nil,
            exitCode: ended ? 0 : nil,
            windows: 0,
            group: nil
        )
    }

    private func snapshot(_ projects: [Project], _ sessions: [SessionSummary] = []) -> HavenSnapshot {
        var snapshot = HavenSnapshot()
        snapshot.apply(.state(LinkState(projects: projects, sessions: sessions)))
        return snapshot
    }

    @Test func aSessionThatRunsCanGetANewName() {
        let shop = Project(id: UUID(), name: "Shop", folder: "/")
        let snapshot = snapshot([shop], [session("aaaaaaaa", in: shop.id)])

        #expect(snapshot.canRename(.session(SessionID("aaaaaaaa")!)))
    }

    @Test func anEndedSessionAndASessionThatIsGoneKeepTheirNames() {
        let shop = Project(id: UUID(), name: "Shop", folder: "/")
        let snapshot = snapshot([shop], [session("aaaaaaaa", in: shop.id, ended: true)])

        #expect(!snapshot.canRename(.session(SessionID("aaaaaaaa")!)))
        #expect(!snapshot.canRename(.session(SessionID("bbbbbbbb")!)))
    }

    // "Rename…" of the menu of a project is there for the home folder too.
    @Test func eachProjectCanGetANewNameAlsoTheHomeFolder() {
        let home = Project(id: UUID(), name: "Home folder", folder: "/Users/someone", isHomeFolder: true)
        let shop = Project(id: UUID(), name: "Shop", folder: "/Users/someone/Code/shop")
        let snapshot = snapshot([home, shop])

        #expect(snapshot.canRename(.project(home.id)))
        #expect(snapshot.canRename(.project(shop.id)))
    }

    @Test func aProjectThatIsGoneHasNoRow() {
        let snapshot = snapshot([Project(id: UUID(), name: "Shop", folder: "/")])

        #expect(!snapshot.canRename(.project(UUID())))
    }

    @Test func aGroupCanGetANewNameInEachProject() {
        let shop = Project(id: UUID(), name: "Shop", folder: "/", groups: [], sessionOrder: [])
        let api = Project(id: UUID(), name: "API", folder: "/api", groups: [reviews], sessionOrder: [])
        let snapshot = snapshot([shop, api])

        #expect(snapshot.group(reviews.id) == reviews)
        #expect(snapshot.canRename(.group(reviews.id)))
    }

    @Test func aGroupThatIsGoneHasNoRow() {
        let shop = Project(id: UUID(), name: "Shop", folder: "/", groups: [reviews], sessionOrder: [])
        let snapshot = snapshot([shop])

        #expect(snapshot.group(UUID()) == nil)
        #expect(!snapshot.canRename(.group(UUID())))
    }
}
