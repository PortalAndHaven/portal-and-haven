import Foundation
import HavenTestSupport
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenWire

struct ProjectOrderTests {
    private func state(with names: [String]) throws -> HavenState {
        var state = HavenState(havenName: "Test Mac", homeFolder: "/Users/someone")
        for name in names {
            try state.addProject(name: name, folder: "/Users/someone/\(name)") { _ in true }
        }
        return state
    }

    private func ids(_ names: [String], in state: HavenState) -> [UUID] {
        names.compactMap { name in state.projects.first { $0.name == name }?.id }
    }

    @Test func theProjectsGetTheNewOrderWithTheHomeFolderAtEachPlace() throws {
        var state = try state(with: ["Shop", "Admin"])

        state.orderProjects(ids(["Shop", "Home folder", "Admin"], in: state))

        #expect(state.projects.map(\.name) == ["Shop", "Home folder", "Admin"])
        #expect(state.homeFolderProject.name == "Home folder")
    }

    @Test func aProjectThatTheClientDidNotKnowComesAfterTheOthers() throws {
        var state = try state(with: ["Shop", "Admin", "New"])

        state.orderProjects(ids(["Admin", "Shop", "Home folder"], in: state) + [UUID()])

        #expect(state.projects.map(\.name) == ["Admin", "Shop", "Home folder", "New"])
    }

    @Test func eachClientGetsTheNewOrderAndItStaysAfterARestart() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let portal = try haven.client("Portal", followsProjectOrder: true)
        let phone = try haven.client("Portal on the iPhone", followsProjectOrder: true)
        let olderPortal = try haven.client("Portal of before the order")
        for client in [portal, phone, olderPortal] {
            try client.send(.watch)
        }
        let home = try #require(try portal.state()?.projects.first?.id)
        let shop = try #require(try portal.addProject("Shop", folder: haven.folder("user/shop")))
        let admin = try #require(try portal.addProject("Admin", folder: haven.folder("user/admin")))

        let request = portal.nextRequest()
        try portal.send(.orderProjects(OrderProjects(request: request, projects: [admin, home, shop])))
        let done = try portal.done(request)
        let told = try phone.wait { message -> [UUID]? in
            if case .projectOrderChanged(let change) = message { change.projects } else { nil }
        }
        let stillAnswers = try olderPortal.addProject("Later", folder: haven.folder("user/later")) != nil
        haven.stop(daemon)
        let restarted = try haven.startDaemon()
        defer { haven.stop(restarted) }
        let next = try haven.client("Portal")
        try next.send(.watch)

        #expect(portal.connection.welcome.ordersProjects == true)
        #expect(done != nil)
        #expect(told == [admin, home, shop])
        #expect(stillAnswers)
        #expect(!olderPortal.received.contains { if case .projectOrderChanged = $0 { true } else { false } })
        #expect(try next.state()?.projects.map(\.name) == ["Admin", "Home folder", "Shop", "Later"])
    }
}
