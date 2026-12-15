import Foundation
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenWire

// The groups of a project and the order of its sessions in the state of Haven.
struct GroupStateTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func state() -> HavenState {
        HavenState(havenName: "Test Mac", homeFolder: "/Users/someone")
    }

    private func session(_ name: String, in project: UUID, at seconds: TimeInterval, group: UUID? = nil) -> StoredSession {
        var session = StoredSession(id: SessionID(name)!, project: project, program: .terminal, command: [], folder: "/Users/someone", startedAt: start.addingTimeInterval(seconds))
        session.group = group
        return session
    }

    private func order(of project: UUID, in state: HavenState) -> [String] {
        state.projects.first { $0.id == project }?.sessionOrder?.map(\.rawValue) ?? []
    }

    @Test func aNewProjectHasNoGroupsAndAnEmptyOrder() throws {
        var state = state()
        let shop = try state.addProject(name: "Shop", folder: "/", folderExists: { _ in true })

        #expect(state.projects[0].groups == [])
        #expect(state.projects[0].sessionOrder == [])
        #expect(shop.groups == [])
        #expect(shop.sessionOrder == [])
    }

    @Test func aStateFileOfBeforeTheGroupsGetsEmptyGroups() throws {
        let stored = try JSONEncoder().encode(state())
        var fields = try #require(try JSONSerialization.jsonObject(with: stored) as? [String: Any])
        var projects = try #require(fields["projects"] as? [[String: Any]])
        projects[0]["groups"] = nil
        projects[0]["sessionOrder"] = nil
        fields["projects"] = projects

        let read = try JSONDecoder().decode(HavenState.self, from: JSONSerialization.data(withJSONObject: fields))

        #expect(read.projects[0].groups == [])
        #expect(read.projects[0].sessionOrder == [])
    }

    @Test func aGroupGetsItsNameWithoutTheSpacesAroundIt() throws {
        var state = state()
        let project = state.projects[0].id

        let group = try state.addGroup(to: project, name: "  PR Reviews \n")

        #expect(state.projects[0].groups == [ProjectGroup(id: group.id, name: "PR Reviews")])
    }

    @Test func aGroupNeedsANameAndAProject() {
        var state = state()

        #expect(throws: StateError.emptyGroupName) {
            try state.addGroup(to: state.projects[0].id, name: " ")
        }
        #expect(throws: StateError.projectNotFound) {
            try state.addGroup(to: UUID(), name: "PR Reviews")
        }
        #expect(state.projects[0].groups == [])
    }

    @Test func aGroupGetsANewNameAndAGroupThatIsGoneGivesTheReason() throws {
        var state = state()
        let group = try state.addGroup(to: state.projects[0].id, name: "PR Reviews")

        let project = try state.renameGroup(group.id, to: "Reviews")

        #expect(project == state.projects[0].id)
        #expect(state.projects[0].groups?.first?.name == "Reviews")
        #expect(throws: StateError.groupNotFound) {
            try state.renameGroup(UUID(), to: "Other")
        }
    }

    @Test func aRemovedGroupLeavesItsSessionsInTheProjectAndLeavesTheTemplates() throws {
        var state = state()
        let project = state.projects[0].id
        let group = try state.addGroup(to: project, name: "PR Reviews")
        state.addSession(session("aaaaaaaa", in: project, at: 0, group: group.id))
        state.addSession(session("bbbbbbbb", in: project, at: 1))
        try state.saveTemplate(Template(name: "Review", program: .claudeCode, project: project, group: group.id))

        let removed = try state.removeGroup(group.id)

        #expect(removed.project == project)
        #expect(removed.sessions.map(\.rawValue) == ["aaaaaaaa"])
        #expect(state.projects[0].groups == [])
        #expect(state.sessions.allSatisfy { $0.group == nil })
        #expect(order(of: project, in: state) == ["aaaaaaaa", "bbbbbbbb"])
        #expect(state.templates.templates.first?.group == nil)
        #expect(state.templates.templates.first?.project == project)
    }

    @Test func aTemplateKeepsOnlyAGroupOfItsOwnProject() throws {
        var state = state()
        let project = state.projects[0].id
        let group = try state.addGroup(to: project, name: "PR Reviews")

        try state.saveTemplate(Template(name: "With group", program: .terminal, project: project, group: group.id))
        try state.saveTemplate(Template(name: "Unknown group", program: .terminal, project: project, group: UUID()))
        try state.saveTemplate(Template(name: "No project", program: .terminal, group: group.id))

        #expect(state.templates.templates.map(\.group) == [group.id, nil, nil])
    }

    @Test func aNewSessionComesAtTheEndAndASessionThatContinuesTakesThePlaceOfTheEndedOne() throws {
        var state = state()
        let project = state.projects[0].id
        state.addSession(session("aaaaaaaa", in: project, at: 0))
        state.addSession(session("bbbbbbbb", in: project, at: 1))
        var continued = session("cccccccc", in: project, at: 2)
        continued.continues = SessionID("aaaaaaaa")

        state.addSession(continued)

        #expect(order(of: project, in: state) == ["cccccccc", "bbbbbbbb"])
    }

    @Test func aSessionMovesIntoAGroupBeforeASessionOfThatGroup() throws {
        var state = state()
        let project = state.projects[0].id
        let group = try state.addGroup(to: project, name: "PR Reviews")
        state.addSession(session("aaaaaaaa", in: project, at: 0, group: group.id))
        state.addSession(session("bbbbbbbb", in: project, at: 1, group: group.id))
        state.addSession(session("cccccccc", in: project, at: 2))

        let changed = try state.moveSession(SessionID("cccccccc")!, to: project, group: group.id, before: SessionID("bbbbbbbb"))

        #expect(changed == [project])
        #expect(state.sessions.first { $0.id.rawValue == "cccccccc" }?.group == group.id)
        #expect(order(of: project, in: state) == ["aaaaaaaa", "cccccccc", "bbbbbbbb"])
    }

    @Test func withoutASessionBeforeItASessionGoesToTheEndOfItsPlace() throws {
        var state = state()
        let project = state.projects[0].id
        let group = try state.addGroup(to: project, name: "PR Reviews")
        state.addSession(session("aaaaaaaa", in: project, at: 0, group: group.id))
        state.addSession(session("bbbbbbbb", in: project, at: 1))
        state.addSession(session("cccccccc", in: project, at: 2))

        _ = try state.moveSession(SessionID("cccccccc")!, to: project, group: group.id, before: nil)
        _ = try state.moveSession(SessionID("aaaaaaaa")!, to: project, group: nil, before: nil)

        #expect(order(of: project, in: state) == ["cccccccc", "bbbbbbbb", "aaaaaaaa"])
        #expect(state.sessions.first { $0.id.rawValue == "aaaaaaaa" }?.group == nil)
        #expect(state.sessions.first { $0.id.rawValue == "cccccccc" }?.group == group.id)
    }

    @Test func aSessionMovesToADifferentProjectAndKeepsItsFolder() throws {
        var state = state()
        let home = state.projects[0].id
        let shop = try state.addProject(name: "Shop", folder: "/", folderExists: { _ in true }).id
        state.addSession(session("aaaaaaaa", in: home, at: 0))
        state.addSession(session("bbbbbbbb", in: home, at: 1))
        state.addSession(session("cccccccc", in: shop, at: 2))

        let changed = try state.moveSession(SessionID("aaaaaaaa")!, to: shop, group: nil, before: SessionID("cccccccc"))

        #expect(Set(changed) == [home, shop])
        #expect(order(of: home, in: state) == ["bbbbbbbb"])
        #expect(order(of: shop, in: state) == ["aaaaaaaa", "cccccccc"])
        #expect(state.sessions.first { $0.id.rawValue == "aaaaaaaa" }?.project == shop)
        #expect(state.sessions.first { $0.id.rawValue == "aaaaaaaa" }?.folder == "/Users/someone")
    }

    @Test func aSessionCannotMoveToAGroupOfADifferentProject() throws {
        var state = state()
        let home = state.projects[0].id
        let shop = try state.addProject(name: "Shop", folder: "/", folderExists: { _ in true }).id
        let group = try state.addGroup(to: shop, name: "PR Reviews")
        state.addSession(session("aaaaaaaa", in: home, at: 0))

        #expect(throws: StateError.groupNotFound) {
            try state.moveSession(SessionID("aaaaaaaa")!, to: home, group: group.id, before: nil)
        }
        #expect(throws: StateError.sessionNotFound) {
            try state.moveSession(SessionID("zzzzzzzz")!, to: home, group: nil, before: nil)
        }
        #expect(state.sessions[0].project == home)
    }

    @Test func anEndedSessionThatWaitsForCloseKeepsItsPlaceAtAMove() throws {
        var state = state()
        let project = state.projects[0].id
        state.addSession(session("aaaaaaaa", in: project, at: 0))
        state.addSession(session("bbbbbbbb", in: project, at: 1))
        state.addSession(session("cccccccc", in: project, at: 2))
        let crashed = state.sessions.removeFirst()

        _ = try state.moveSession(SessionID("cccccccc")!, to: project, group: nil, before: SessionID("bbbbbbbb"), ended: [crashed])

        #expect(order(of: project, in: state) == ["aaaaaaaa", "cccccccc", "bbbbbbbb"])
    }

    @Test func anEndedSessionThatWaitsForCloseMovesIntoAGroup() throws {
        var state = state()
        let project = state.projects[0].id
        let group = try state.addGroup(to: project, name: "PR Reviews")
        state.addSession(session("aaaaaaaa", in: project, at: 0, group: group.id))
        state.addSession(session("bbbbbbbb", in: project, at: 1))
        let crashed = state.sessions.removeLast()

        let changed = try state.moveSession(crashed.id, to: project, group: group.id, before: SessionID("aaaaaaaa"), ended: [crashed])

        #expect(changed == [project])
        #expect(order(of: project, in: state) == ["bbbbbbbb", "aaaaaaaa"])
        #expect(state.sessions.map(\.id.rawValue) == ["aaaaaaaa"])
    }
}

// The move of an ended session. Its record is in the history and not in the state.
struct EndedSessionMoveTests {
    private func crashedSession(in engine: HavenEngine, store: HavenStore, haven: TestHaven, tool: Bool = false) throws -> SessionID {
        let id = try engine.startSession(project: store.state.homeFolderProject.id, program: .terminal, size: haven.size)
        if tool {
            try engine.report(SessionReport(request: 1, session: id, state: .started, tool: "claude-code", process: nil, text: nil, conversation: "conversation-1", conversationFile: nil, at: Date(timeIntervalSince1970: 1_700_000_000)))
        }
        try haven.type("kill -SEGV $$\r", in: id)
        try #require(try haven.wait(engine) { store.endedSessions().contains { $0.id == id } })
        return id
    }

    @Test func aCrashedSessionMovesIntoAGroupAndGetsAPlaceInTheOrder() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try HavenEngine(store: store, paths: haven.paths, environment: haven.environment, terminfoFolder: nil)
        let home = store.state.homeFolderProject.id
        let shop = try engine.addProject(name: "Shop", folder: haven.userHome)
        let group = try engine.addGroup(to: shop.id, name: "Ticket")
        let id = try crashedSession(in: engine, store: store, haven: haven)
        var changes: [HavenChange] = []
        engine.onChange = { changes.append($0) }

        try engine.moveSession(id, to: shop.id, group: group.id, before: nil)

        let moved = try #require(store.endedSessions().first { $0.id == id })
        #expect(moved.project == shop.id)
        #expect(moved.group == group.id)
        #expect(store.state.projects.first { $0.id == shop.id }?.sessionOrder == [id])
        #expect(store.state.projects.first { $0.id == home }?.sessionOrder == [])
        #expect(changes.contains(.sessionEnded(moved)))
        #expect(changes.contains(.projectChanged(shop.id)))
    }

    @Test func anEndedSessionThatOnlyTheSearchFindsMovesWithNoPlaceInAnOrder() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try HavenEngine(store: store, paths: haven.paths, environment: haven.environment, terminfoFolder: nil)
        let home = store.state.homeFolderProject.id
        let group = try engine.addGroup(to: home, name: "Ticket")
        let id = try crashedSession(in: engine, store: store, haven: haven, tool: true)
        try engine.closeSession(id)
        try #require(store.endedSessions().first { $0.id == id }?.closedAt != nil)

        try engine.moveSession(id, to: home, group: group.id, before: nil)

        #expect(store.endedSessions().first { $0.id == id }?.group == group.id)
        #expect(store.state.projects.first { $0.id == home }?.sessionOrder == [])
    }

    @Test func anEndedSessionCannotMoveToAPlaceThatIsGone() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try HavenEngine(store: store, paths: haven.paths, environment: haven.environment, terminfoFolder: nil)
        let home = store.state.homeFolderProject.id
        let id = try crashedSession(in: engine, store: store, haven: haven)

        #expect(throws: StateError.groupNotFound) {
            try engine.moveSession(id, to: home, group: UUID(), before: nil)
        }
        #expect(throws: StateError.sessionNotFound) {
            try engine.moveSession(SessionID("zzzzzzzz")!, to: home, group: nil, before: nil)
        }
        #expect(store.endedSessions().first { $0.id == id }?.group == nil)
    }
}

// The groups for the clients of the real daemon.
struct GroupLinkTests {
    private func project(_ id: UUID, in client: TestClient) throws -> Project? {
        try client.wait { message -> Project? in
            guard case .projectChanged(let project) = message, project.id == id else {
                return nil
            }
            return project
        }
    }

    @Test func aGroupAndAMoveReachEachClientThatWatches() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let watcher = try haven.client("watcher")
        try watcher.send(.watch)
        let home = try #require(try watcher.state()?.projects.first)
        let other = try haven.client("other")
        let size = TerminalSize(columns: 80, rows: 24, cellWidth: 8, cellHeight: 17)
        let first = try #require(try other.startSession(in: home.id, size: size))
        let second = try #require(try other.startSession(in: home.id, size: size))

        let request = other.nextRequest()
        try other.send(.addGroup(AddGroup(request: request, project: home.id, name: "PR Reviews")))
        let group = try #require(try other.done(request)?.group)
        let withGroup = try project(home.id, in: watcher)
        let move = other.nextRequest()
        try other.send(.moveSession(MoveSession(request: move, session: second, project: home.id, group: group, before: nil)))
        let moved = try other.done(move)
        let inGroup = try watcher.session(second) { $0.group == group }

        #expect(home.groups == [])
        #expect(withGroup?.groups == [ProjectGroup(id: group, name: "PR Reviews")])
        #expect(moved != nil)
        #expect(inGroup != nil)
        #expect(try watcher.wait { message -> [SessionID]? in
            guard case .projectChanged(let project) = message, project.id == home.id, project.sessionOrder?.count == 2 else {
                return nil
            }
            return project.sessionOrder
        } == [first, second])
    }

    @Test func aGroupThatEndsItsSessionsEndsThemAndTheEmptyNameGivesTheReason() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let client = try haven.client()
        try client.send(.watch)
        let home = try #require(try client.state()?.projects.first)
        let size = TerminalSize(columns: 80, rows: 24, cellWidth: 8, cellHeight: 17)
        let add = client.nextRequest()
        try client.send(.addGroup(AddGroup(request: add, project: home.id, name: "Ticket")))
        let group = try #require(try client.done(add)?.group)
        let start = client.nextRequest()
        try client.send(.startSession(StartSession(request: start, project: home.id, program: .terminal, size: size, group: group)))
        let session = try #require(try client.done(start)?.session)
        let started = try client.session(session) { $0.group == group && $0.windows != nil }

        let rename = client.nextRequest()
        try client.send(.renameGroup(RenameGroup(request: rename, group: group, name: " ")))
        let failure = try client.failure(rename)
        let remove = client.nextRequest()
        try client.send(.removeGroup(RemoveGroup(request: remove, group: group, endsSessions: true)))
        let removed = try client.done(remove)

        #expect(started != nil)
        #expect(failure?.reason == "A group needs a name.")
        #expect(removed != nil)
        #expect(try client.removal(of: session) != nil)
    }

    @Test func aClientGetsANewGroupInAMessageTypeThatAnOlderPortalKnows() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let older = try haven.client("older")
        try older.send(.watch)
        let home = try #require(try older.state()?.projects.first)
        let other = try haven.client("other")

        let request = other.nextRequest()
        try other.send(.addGroup(AddGroup(request: request, project: home.id, name: "PR Reviews")))
        _ = try other.done(request)
        let changed = try project(home.id, in: older)

        #expect(changed?.groups?.count == 1)
    }
}
