import Foundation
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenWire

// The one order of the groups and the sessions of a project in the state of Haven.
struct OneOrderStateTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func state() -> HavenState {
        HavenState(havenName: "Test Mac", homeFolder: "/Users/someone")
    }

    private func session(_ name: String, in project: UUID, at seconds: TimeInterval = 0, group: UUID? = nil) -> StoredSession {
        var session = StoredSession(id: SessionID(name)!, project: project, program: .terminal, command: [], folder: "/Users/someone", startedAt: start.addingTimeInterval(seconds))
        session.group = group
        return session
    }

    private func item(_ name: String) -> ProjectItem {
        .session(SessionID(name)!)
    }

    // The top level of a project as a list shows it: the name of a group, and the id of a session
    // with no group.
    private func topLevel(of project: UUID, in state: HavenState, ended: [StoredSession] = []) -> [String] {
        let value = state.projects.first { $0.id == project }
        let listed = state.sessions + ended
        return state.orderedItems(of: project, in: listed).compactMap { item in
            switch item {
            case .group(let id):
                return value?.group(id)?.name
            case .session(let id):
                let session = listed.first { $0.id == id }
                return value?.group(session?.group) == nil ? id.rawValue : nil
            }
        }
    }

    private func sessions(of group: UUID, in project: UUID, in state: HavenState) -> [String] {
        state.orderedSessions(of: project, in: state.sessions).filter { $0.group == group }.map(\.id.rawValue)
    }

    // What a Portal of before the one order shows: the groups in the order of `groups`, and each
    // place in the order of `sessionOrder`.
    private func olderPortal(_ project: UUID, in state: HavenState) -> [String] {
        let value = state.projects.first { $0.id == project }
        let sorted = SessionOrder.sorted(state.sessions.filter { $0.project == project }, by: value?.sessionOrder, id: \.id, startedAt: \.startedAt)
        let groups = (value?.groups ?? []).flatMap { group in [group.name] + sorted.filter { $0.group == group.id }.map(\.id.rawValue) }
        return groups + sorted.filter { value?.group($0.group) == nil }.map(\.id.rawValue)
    }

    private func isInStep(_ state: HavenState) -> Bool {
        state.projects.allSatisfy { $0.sessionOrder == $0.listOrder?.compactMap(\.session) }
    }

    // A project with the groups "One" and "Two" first, and then the sessions a and b.
    private func filled() throws -> (state: HavenState, project: UUID, one: ProjectGroup, two: ProjectGroup) {
        var state = state()
        let project = state.projects[0].id
        let one = try state.addGroup(to: project, name: "One")
        let two = try state.addGroup(to: project, name: "Two")
        state.addSession(session("aaaaaaaa", in: project))
        state.addSession(session("bbbbbbbb", in: project, at: 1))
        state.addSession(session("mmmmmmmm", in: project, at: 2, group: one.id))
        state.addSession(session("pppppppp", in: project, at: 3, group: one.id))
        return (state, project, one, two)
    }

    @Test func aNewProjectHasAnEmptyOrder() throws {
        var state = state()
        let shop = try state.addProject(name: "Shop", folder: "/", folderExists: { _ in true })

        #expect(state.projects[0].listOrder == [])
        #expect(shop.listOrder == [])
    }

    @Test func aStateFileOfBeforeTheOneOrderGetsItsGroupsAndThenItsSessions() throws {
        var (state, project, one, two) = try filled()
        _ = try state.moveSession(SessionID("bbbbbbbb")!, to: project, group: nil, before: SessionID("aaaaaaaa"))
        let stored = try JSONEncoder().encode(state)
        var fields = try #require(try JSONSerialization.jsonObject(with: stored) as? [String: Any])
        var projects = try #require(fields["projects"] as? [[String: Any]])
        projects[0]["listOrder"] = nil
        // A session that the order of the file does not have comes after the others.
        projects[0]["sessionOrder"] = ["bbbbbbbb", "mmmmmmmm", "aaaaaaaa"]
        fields["projects"] = projects

        let read = try JSONDecoder().decode(HavenState.self, from: JSONSerialization.data(withJSONObject: fields))

        #expect(read.version == state.version)
        #expect(read.projects[0].listOrder == [.group(one.id), .group(two.id), item("bbbbbbbb"), item("mmmmmmmm"), item("aaaaaaaa"), item("pppppppp")])
        #expect(topLevel(of: project, in: read) == ["One", "Two", "bbbbbbbb", "aaaaaaaa"])
        #expect(sessions(of: one.id, in: project, in: read) == ["mmmmmmmm", "pppppppp"])
        #expect(isInStep(read))
    }

    @Test func aStateFileWithTheOneOrderKeepsIt() throws {
        var (state, project, _, two) = try filled()
        try state.moveGroup(two.id, before: nil)

        let read = try JSONDecoder().decode(HavenState.self, from: JSONEncoder().encode(state))

        #expect(read == state)
        #expect(topLevel(of: project, in: read) == ["One", "aaaaaaaa", "bbbbbbbb", "Two"])
    }

    @Test func aGroupMovesBeforeASessionBeforeAGroupAndToTheEnd() throws {
        var (state, project, one, two) = try filled()

        try state.moveGroup(one.id, before: item("bbbbbbbb"))
        let beforeASession = topLevel(of: project, in: state)
        try state.moveGroup(one.id, before: nil)
        let atTheEnd = topLevel(of: project, in: state)
        try state.moveGroup(one.id, before: .group(two.id))
        let beforeAGroup = topLevel(of: project, in: state)

        #expect(beforeASession == ["Two", "aaaaaaaa", "One", "bbbbbbbb"])
        #expect(atTheEnd == ["Two", "aaaaaaaa", "bbbbbbbb", "One"])
        #expect(beforeAGroup == ["One", "Two", "aaaaaaaa", "bbbbbbbb"])
        #expect(sessions(of: one.id, in: project, in: state) == ["mmmmmmmm", "pppppppp"])
        #expect(isInStep(state))
    }

    @Test func aGroupThatMovesBeforeItselfStaysAndAnItemThatIsNotAtTheTopLevelGivesTheEnd() throws {
        var (state, project, one, two) = try filled()
        try state.moveGroup(one.id, before: item("bbbbbbbb"))
        let before = state

        try state.moveGroup(one.id, before: .group(one.id))
        let afterItself = state
        try state.moveGroup(two.id, before: item("mmmmmmmm"))

        #expect(afterItself == before)
        #expect(topLevel(of: project, in: state) == ["aaaaaaaa", "One", "bbbbbbbb", "Two"])
        #expect(throws: StateError.groupNotFound) {
            try state.moveGroup(UUID(), before: nil)
        }
    }

    @Test func aPortalOfBeforeTheOneOrderSeesTheSessionsInTheSameOrder() throws {
        var (state, project, one, two) = try filled()

        try state.moveGroup(one.id, before: nil)
        _ = try state.moveSession(SessionID("bbbbbbbb")!, to: project, group: nil, before: nil, beforeGroup: two.id)
        _ = try state.moveSession(SessionID("pppppppp")!, to: project, group: one.id, before: SessionID("mmmmmmmm"))

        #expect(topLevel(of: project, in: state) == ["bbbbbbbb", "Two", "aaaaaaaa", "One"])
        #expect(olderPortal(project, in: state) == ["One", "pppppppp", "mmmmmmmm", "Two", "bbbbbbbb", "aaaaaaaa"])
        #expect(state.projects[0].groups == [one, two])
        #expect(isInStep(state))
    }

    @Test func aSessionGoesBeforeAGroupOfTheTopLevel() throws {
        var (state, project, one, two) = try filled()

        _ = try state.moveSession(SessionID("bbbbbbbb")!, to: project, group: nil, before: nil, beforeGroup: two.id)
        let fromTheTopLevel = topLevel(of: project, in: state)
        _ = try state.moveSession(SessionID("mmmmmmmm")!, to: project, group: nil, before: nil, beforeGroup: one.id)

        #expect(fromTheTopLevel == ["One", "bbbbbbbb", "Two", "aaaaaaaa"])
        #expect(topLevel(of: project, in: state) == ["mmmmmmmm", "One", "bbbbbbbb", "Two", "aaaaaaaa"])
        #expect(sessions(of: one.id, in: project, in: state) == ["pppppppp"])
        #expect(isInStep(state))
    }

    @Test func theGroupBeforeASessionIsOnlyForASessionWithNoGroup() throws {
        var (state, project, one, two) = try filled()

        _ = try state.moveSession(SessionID("aaaaaaaa")!, to: project, group: one.id, before: nil, beforeGroup: two.id)

        #expect(sessions(of: one.id, in: project, in: state) == ["mmmmmmmm", "pppppppp", "aaaaaaaa"])
        #expect(topLevel(of: project, in: state) == ["One", "Two", "bbbbbbbb"])
    }

    @Test func aSessionWithNoPlaceGoesToTheEndOfTheProjectAlsoAfterAGroup() throws {
        var (state, project, one, _) = try filled()
        try state.moveGroup(one.id, before: nil)

        _ = try state.moveSession(SessionID("aaaaaaaa")!, to: project, group: nil, before: nil)
        state.addSession(session("cccccccc", in: project, at: 9))

        #expect(topLevel(of: project, in: state) == ["Two", "bbbbbbbb", "One", "aaaaaaaa", "cccccccc"])
        #expect(isInStep(state))
    }

    @Test func aNewGroupGoesAfterTheLastGroupAndFirstInAProjectWithNoGroup() throws {
        var state = state()
        let project = state.projects[0].id
        state.addSession(session("aaaaaaaa", in: project))
        state.addSession(session("bbbbbbbb", in: project, at: 1))

        let one = try state.addGroup(to: project, name: "One")
        let first = topLevel(of: project, in: state)
        try state.moveGroup(one.id, before: item("bbbbbbbb"))
        _ = try state.addGroup(to: project, name: "Two")

        #expect(first == ["One", "aaaaaaaa", "bbbbbbbb"])
        #expect(topLevel(of: project, in: state) == ["aaaaaaaa", "One", "Two", "bbbbbbbb"])
        #expect(isInStep(state))
    }

    @Test func aNewGroupGoesBeforeAnItemOfTheTopLevel() throws {
        var (state, project, one, _) = try filled()

        _ = try state.addGroup(to: project, name: "At a session", before: item("bbbbbbbb"))
        _ = try state.addGroup(to: project, name: "At a group", before: .group(one.id))
        // A session of a group is no item of the top level, so the rule with no item applies.
        _ = try state.addGroup(to: project, name: "Not at the top level", before: item("mmmmmmmm"))

        #expect(topLevel(of: project, in: state) == ["At a group", "One", "Two", "aaaaaaaa", "At a session", "Not at the top level", "bbbbbbbb"])
    }

    @Test func theSessionsOfARemovedGroupTakeItsPlaceInTheirOwnOrder() throws {
        var (state, project, one, _) = try filled()
        try state.moveGroup(one.id, before: item("bbbbbbbb"))
        _ = try state.moveSession(SessionID("pppppppp")!, to: project, group: one.id, before: SessionID("mmmmmmmm"))

        let removed = try state.removeGroup(one.id)

        #expect(Set(removed.sessions.map(\.rawValue)) == ["mmmmmmmm", "pppppppp"])
        #expect(topLevel(of: project, in: state) == ["Two", "aaaaaaaa", "pppppppp", "mmmmmmmm", "bbbbbbbb"])
        #expect(state.projects[0].listOrder?.contains(.group(one.id)) == false)
        #expect(isInStep(state))
    }

    @Test func aSessionThatContinuesAnEndedSessionTakesItsPlaceInTheOneOrder() throws {
        var (state, project, one, _) = try filled()
        try state.moveGroup(one.id, before: item("bbbbbbbb"))
        var again = session("cccccccc", in: project, at: 9)
        again.continues = SessionID("aaaaaaaa")
        state.sessions.removeAll { $0.id.rawValue == "aaaaaaaa" }

        state.addSession(again)

        #expect(topLevel(of: project, in: state) == ["Two", "cccccccc", "One", "bbbbbbbb"])
        #expect(isInStep(state))
    }

    @Test func anEndedSessionThatTheListsStillShowKeepsItsPlaceAtAMoveOfAGroup() throws {
        var (state, project, one, _) = try filled()
        let crashed = try #require(state.sessions.first { $0.id.rawValue == "aaaaaaaa" })
        state.sessions.removeAll { $0.id == crashed.id }

        try state.moveGroup(one.id, before: nil, ended: [crashed])

        #expect(topLevel(of: project, in: state, ended: [crashed]) == ["Two", "aaaaaaaa", "bbbbbbbb", "One"])
    }

    @Test func aSessionThatTheListsNoLongerShowLeavesTheOneOrder() throws {
        var (state, project, one, _) = try filled()
        state.sessions.removeAll { $0.id.rawValue == "aaaaaaaa" }
        state.forgetOrder(of: SessionID("aaaaaaaa")!)
        let afterForget = state.projects[0].listOrder
        // An id that nothing in the lists has anymore goes away at the next write of the order.
        state.projects[0].listOrder?.append(item("zzzzzzzz"))

        try state.moveGroup(one.id, before: nil)

        #expect(afterForget?.contains(item("aaaaaaaa")) == false)
        #expect(state.projects[0].listOrder?.contains(item("zzzzzzzz")) == false)
        #expect(topLevel(of: project, in: state) == ["Two", "bbbbbbbb", "One"])
        #expect(isInStep(state))
    }

    @Test func aGroupThatTheOrderDoesNotHaveComesFirstAndSuchASessionComesLast() throws {
        var (state, project, one, _) = try filled()
        state.projects[0].listOrder = [item("bbbbbbbb")]

        #expect(topLevel(of: project, in: state) == ["One", "Two", "bbbbbbbb", "aaaaaaaa"])
        #expect(sessions(of: one.id, in: project, in: state) == ["mmmmmmmm", "pppppppp"])
    }

    @Test func aToolSessionNextToASessionGoesBeforeTheGroupThatFollows() throws {
        var (state, project, one, _) = try filled()
        try state.moveGroup(one.id, before: item("bbbbbbbb"))

        for name in ["xxxxxxxx", "yyyyyyyy", "zzzzzzzz"] {
            let place = state.place(ofAToolSessionIn: "/Users/someone/outside", nextTo: SessionID("aaaaaaaa"))
            #expect(place.before == .group(one.id))
            _ = try state.addToolSession(session(name, in: place.project, at: 10), at: place)
        }

        #expect(topLevel(of: project, in: state) == ["Two", "aaaaaaaa", "xxxxxxxx", "yyyyyyyy", "zzzzzzzz", "One", "bbbbbbbb"])
        #expect(isInStep(state))
    }

    @Test func aToolSessionNextToTheLastSessionOfAGroupStaysInThatGroup() throws {
        var (state, project, one, _) = try filled()
        try state.moveGroup(one.id, before: item("bbbbbbbb"))

        let place = state.place(ofAToolSessionIn: "/Users/someone/outside", nextTo: SessionID("pppppppp"))
        _ = try state.addToolSession(session("xxxxxxxx", in: place.project, at: 10), at: place)

        #expect(place.group == one.id)
        #expect(place.before == nil)
        #expect(sessions(of: one.id, in: project, in: state) == ["mmmmmmmm", "pppppppp", "xxxxxxxx"])
        #expect(topLevel(of: project, in: state) == ["Two", "aaaaaaaa", "One", "bbbbbbbb"])
    }
}

// The one order over a connection to the real daemon.
struct OneOrderLinkTests {
    private let size = TerminalSize(columns: 80, rows: 24, cellWidth: 8, cellHeight: 17)

    private func project(_ id: UUID, in client: TestClient, where fits: @escaping (Project) -> Bool) throws -> Project? {
        try client.wait { message -> Project? in
            guard case .projectChanged(let project) = message, project.id == id, fits(project) else {
                return nil
            }
            return project
        }
    }

    private func group(_ name: String, in project: UUID, before: ProjectItem? = nil, from client: TestClient) throws -> UUID {
        let request = client.nextRequest()
        try client.send(.addGroup(AddGroup(request: request, project: project, name: name, before: before)))
        return try #require(try client.done(request)?.group)
    }

    @Test func aHavenTellsTheOneOrderFromItsFirstState() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let client = try haven.client()
        try client.send(.watch)

        let home = try #require(try client.state()?.projects.first)

        #expect(home.listOrder == [])
    }

    @Test func aMoveOfAGroupReachesEachClientThatWatches() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let watcher = try haven.client("watcher")
        try watcher.send(.watch)
        let home = try #require(try watcher.state()?.projects.first)
        let other = try haven.client("other")
        let first = try #require(try other.startSession(in: home.id, size: size))
        let second = try #require(try other.startSession(in: home.id, size: size))
        let one = try group("One", in: home.id, from: other)

        let move = other.nextRequest()
        try other.send(.moveGroup(MoveGroup(request: move, group: one, before: .session(second))))
        let moved = try other.done(move)
        let afterTheMove = try project(home.id, in: watcher) { $0.listOrder == [.session(first), .group(one), .session(second)] }
        let toTheEnd = other.nextRequest()
        try other.send(.moveGroup(MoveGroup(request: toTheEnd, group: one)))
        _ = try other.done(toTheEnd)
        let atTheEnd = try project(home.id, in: watcher) { $0.listOrder == [.session(first), .session(second), .group(one)] }

        #expect(moved != nil)
        #expect(afterTheMove?.sessionOrder == [first, second])
        #expect(afterTheMove?.groups == [ProjectGroup(id: one, name: "One")])
        #expect(atTheEnd != nil)
    }

    @Test func aSessionGoesBeforeAGroupAndANewGroupGoesBeforeASession() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let watcher = try haven.client("watcher")
        try watcher.send(.watch)
        let home = try #require(try watcher.state()?.projects.first)
        let other = try haven.client("other")
        let first = try #require(try other.startSession(in: home.id, size: size))
        let second = try #require(try other.startSession(in: home.id, size: size))
        let one = try group("One", in: home.id, from: other)
        let withTheFirstGroup = try project(home.id, in: watcher) { $0.listOrder?.count == 3 }

        let two = try group("Two", in: home.id, before: .session(second), from: other)
        let withTheSecondGroup = try project(home.id, in: watcher) { $0.listOrder?.count == 4 }
        let move = other.nextRequest()
        try other.send(.moveSession(MoveSession(request: move, session: second, project: home.id, beforeGroup: one)))
        _ = try other.done(move)
        let afterTheMove = try project(home.id, in: watcher) { $0.listOrder?.first == .session(second) }

        #expect(withTheFirstGroup?.listOrder == [.group(one), .session(first), .session(second)])
        #expect(withTheSecondGroup?.listOrder == [.group(one), .session(first), .group(two), .session(second)])
        #expect(afterTheMove?.listOrder == [.session(second), .group(one), .session(first), .group(two)])
        #expect(afterTheMove?.sessionOrder == [second, first])
    }

    @Test func aMoveOfAGroupThatIsGoneGivesTheReason() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let client = try haven.client()

        let move = client.nextRequest()
        try client.send(.moveGroup(MoveGroup(request: move, group: UUID())))

        #expect(try client.failure(move)?.reason == "This group no longer exists.")
    }

    @Test func theConnectionOfPortalAsksForTheThreeNewParts() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let connection = HavenConnection(socket: haven.paths.daemonSocket, client: .portal, name: "test", retryDelay: 0.2)
        let snapshots = Recorder<HavenSnapshot>()
        connection.onChange = { snapshots.add($0) }
        defer { connection.stop() }
        connection.start()
        _ = try haven.wait { snapshots.last?.isLoaded == true }
        let home = try #require(snapshots.last?.projects.first)
        let session = try #require(try await connection.startSession(in: home.id, program: .terminal, size: size))

        let one = try #require(try await connection.addGroup(to: home.id, name: "One"))
        let two = try #require(try await connection.addGroup(to: home.id, name: "Two", before: .group(one)))
        try await connection.moveSession(session, to: home.id, group: nil, beforeGroup: one)
        try await connection.moveGroup(two, before: nil)

        #expect(try haven.wait { snapshots.last?.project(home.id)?.listOrder == [.session(session), .group(one), .group(two)] })
        #expect(snapshots.last?.keepsOneOrder == true)
        #expect(snapshots.last?.topLevel(of: home.id).map(\.id) == [.session(session), .group(one), .group(two)])
    }
}
