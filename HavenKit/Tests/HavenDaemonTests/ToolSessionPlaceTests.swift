import Foundation
import HavenTestSupport
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenWire

// The place of a session that the haven tool starts next to a different session, in the state of
// Haven.
struct ToolSessionPlaceStateTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func state() -> HavenState {
        HavenState(havenName: "Test Mac", homeFolder: "/Users/someone")
    }

    private func session(_ name: String, in project: UUID, at seconds: TimeInterval = 0, group: UUID? = nil) -> StoredSession {
        var session = StoredSession(id: SessionID(name)!, project: project, program: .terminal, command: [], folder: "/Users/someone", startedAt: start.addingTimeInterval(seconds))
        session.group = group
        return session
    }

    private func order(of project: UUID, in state: HavenState) -> [String] {
        state.projects.first { $0.id == project }?.sessionOrder?.map(\.rawValue) ?? []
    }

    // A session of the tool with a folder outside each project, so only `nextTo` can give it a
    // different project than the Home folder.
    private func start(_ name: String, nextTo: String?, in state: inout HavenState, ended: [StoredSession] = []) throws -> HavenState.ToolSessionPlace {
        let place = state.place(ofAToolSessionIn: "/Users/someone/outside", nextTo: nextTo.flatMap { SessionID($0) }, ended: ended)
        var session = session(name, in: place.project, at: 10)
        session.folder = "/Users/someone/outside"
        _ = try state.addToolSession(session, at: place, ended: ended)
        return place
    }

    @Test func aSessionNextToASessionWithNoGroupGoesDirectlyAfterItInItsProject() throws {
        var state = state()
        let shop = try state.addProject(name: "Shop", folder: "/Users/someone/Code/shop", folderExists: { _ in true })
        state.addSession(session("aaaaaaaa", in: shop.id))
        state.addSession(session("bbbbbbbb", in: shop.id, at: 1))

        let place = try start("xxxxxxxx", nextTo: "aaaaaaaa", in: &state)

        let started = try #require(state.sessions.first { $0.id.rawValue == "xxxxxxxx" })
        #expect(place == HavenState.ToolSessionPlace(project: shop.id, group: nil, nextTo: SessionID("aaaaaaaa"), before: .session(SessionID("bbbbbbbb")!)))
        #expect(started.project == shop.id)
        #expect(started.group == nil)
        #expect(started.folder == "/Users/someone/outside")
        #expect(order(of: shop.id, in: state) == ["aaaaaaaa", "xxxxxxxx", "bbbbbbbb"])
        #expect(order(of: state.homeFolderProject.id, in: state) == [])
    }

    @Test func aSessionNextToASessionInAGroupGoesIntoThatGroup() throws {
        var state = state()
        let project = state.projects[0].id
        let group = try state.addGroup(to: project, name: "PR Reviews")
        state.addSession(session("aaaaaaaa", in: project, group: group.id))
        state.addSession(session("bbbbbbbb", in: project, at: 1, group: group.id))
        state.addSession(session("cccccccc", in: project, at: 2))

        _ = try start("xxxxxxxx", nextTo: "aaaaaaaa", in: &state)

        #expect(state.sessions.first { $0.id.rawValue == "xxxxxxxx" }?.group == group.id)
        #expect(order(of: project, in: state) == ["aaaaaaaa", "xxxxxxxx", "bbbbbbbb", "cccccccc"])
    }

    @Test func sessionsNextToTheSameSessionKeepTheOrderOfTheirStart() throws {
        var state = state()
        let project = state.projects[0].id
        state.addSession(session("aaaaaaaa", in: project))
        state.addSession(session("bbbbbbbb", in: project, at: 1))

        _ = try start("xxxxxxxx", nextTo: "aaaaaaaa", in: &state)
        _ = try start("yyyyyyyy", nextTo: "aaaaaaaa", in: &state)
        _ = try start("zzzzzzzz", nextTo: "aaaaaaaa", in: &state)

        #expect(order(of: project, in: state) == ["aaaaaaaa", "xxxxxxxx", "yyyyyyyy", "zzzzzzzz", "bbbbbbbb"])
    }

    // A session that the tool started can start a session next to itself. That session stays
    // with it, and a later session next to the first one still goes to the end of the row.
    @Test func aSessionNextToASessionOfTheRowDoesNotBreakTheOrderOfTheStart() throws {
        var state = state()
        let project = state.projects[0].id
        state.addSession(session("aaaaaaaa", in: project))
        state.addSession(session("bbbbbbbb", in: project, at: 1))
        _ = try start("xxxxxxxx", nextTo: "aaaaaaaa", in: &state)
        _ = try start("yyyyyyyy", nextTo: "aaaaaaaa", in: &state)

        _ = try start("pppppppp", nextTo: "xxxxxxxx", in: &state)
        _ = try start("qqqqqqqq", nextTo: "pppppppp", in: &state)
        _ = try start("zzzzzzzz", nextTo: "aaaaaaaa", in: &state)
        _ = try start("rrrrrrrr", nextTo: "xxxxxxxx", in: &state)

        #expect(order(of: project, in: state) == ["aaaaaaaa", "xxxxxxxx", "pppppppp", "qqqqqqqq", "rrrrrrrr", "yyyyyyyy", "zzzzzzzz", "bbbbbbbb"])
    }

    // The list of a project has the sessions of each of its places together. A session of a
    // different place between two sessions of the group does not end the row of the group.
    @Test func theOrderOfTheStartHoldsInAGroupWithASessionOfADifferentPlaceBetween() throws {
        var state = state()
        let project = state.projects[0].id
        let group = try state.addGroup(to: project, name: "PR Reviews")
        state.addSession(session("aaaaaaaa", in: project, group: group.id))
        state.addSession(session("cccccccc", in: project, at: 1))
        state.addSession(session("bbbbbbbb", in: project, at: 2, group: group.id))

        _ = try start("xxxxxxxx", nextTo: "aaaaaaaa", in: &state)
        _ = try start("yyyyyyyy", nextTo: "aaaaaaaa", in: &state)

        let inTheGroup = state.orderedSessions(of: project, in: state.sessions).filter { $0.group == group.id }.map(\.id.rawValue)
        #expect(inTheGroup == ["aaaaaaaa", "xxxxxxxx", "yyyyyyyy", "bbbbbbbb"])
        #expect(state.sessions.first { $0.id.rawValue == "cccccccc" }?.group == nil)
    }

    @Test func aSessionThatTheUserMovedAwayNoLongerCountsForTheOrderOfTheStart() throws {
        var state = state()
        let project = state.projects[0].id
        state.addSession(session("aaaaaaaa", in: project))
        state.addSession(session("bbbbbbbb", in: project, at: 1))
        _ = try start("xxxxxxxx", nextTo: "aaaaaaaa", in: &state)
        _ = try state.moveSession(SessionID("xxxxxxxx")!, to: project, group: nil, before: nil)

        _ = try start("yyyyyyyy", nextTo: "aaaaaaaa", in: &state)

        #expect(order(of: project, in: state) == ["aaaaaaaa", "yyyyyyyy", "bbbbbbbb", "xxxxxxxx"])
    }

    // An ended session that the lists still show has its place. The next session goes after it.
    @Test func anEndedSessionInTheListsKeepsItsPlaceInTheOrderOfTheStart() throws {
        var state = state()
        let project = state.projects[0].id
        state.addSession(session("aaaaaaaa", in: project))
        state.addSession(session("bbbbbbbb", in: project, at: 1))
        _ = try start("xxxxxxxx", nextTo: "aaaaaaaa", in: &state)
        var ended = try #require(state.sessions.first { $0.id.rawValue == "xxxxxxxx" })
        ended.endedAt = start.addingTimeInterval(20)
        state.sessions.removeAll { $0.id == ended.id }

        _ = try start("yyyyyyyy", nextTo: "aaaaaaaa", in: &state, ended: [ended])

        #expect(order(of: project, in: state) == ["aaaaaaaa", "xxxxxxxx", "yyyyyyyy", "bbbbbbbb"])
    }

    @Test func withoutASessionNextToItTheFolderGivesTheProjectAndTheSessionGoesToTheEnd() throws {
        var state = state()
        let home = state.homeFolderProject.id
        state.addSession(session("aaaaaaaa", in: home))

        let place = try start("xxxxxxxx", nextTo: nil, in: &state)

        #expect(place == HavenState.ToolSessionPlace(project: home))
        #expect(state.sessions.first { $0.id.rawValue == "xxxxxxxx" }?.nextTo == nil)
        #expect(order(of: home, in: state) == ["aaaaaaaa", "xxxxxxxx"])
    }

    // The session of `HAVEN_SESSION` can be a session of a different Haven, or one that ended a
    // moment before. The new session then starts as a session with no such variable.
    @Test func aSessionThatDoesNotRunInThisHavenGivesThePlaceOfTheFolder() throws {
        var state = state()
        let home = state.homeFolderProject.id
        let shop = try state.addProject(name: "Shop", folder: "/Users/someone/Code/shop", folderExists: { _ in true })
        state.addSession(session("aaaaaaaa", in: shop.id))

        let place = try start("xxxxxxxx", nextTo: "gggggggg", in: &state)

        #expect(place == HavenState.ToolSessionPlace(project: home))
        #expect(state.sessions.first { $0.id.rawValue == "xxxxxxxx" }?.nextTo == nil)
        #expect(order(of: home, in: state) == ["xxxxxxxx"])
        #expect(order(of: shop.id, in: state) == ["aaaaaaaa"])
    }

    @Test func aSessionNextToASessionWhoseGroupIsGoneStartsDirectlyInTheProject() throws {
        var state = state()
        let project = state.projects[0].id
        state.addSession(session("aaaaaaaa", in: project, group: UUID()))

        let place = try start("xxxxxxxx", nextTo: "aaaaaaaa", in: &state)

        #expect(place.group == nil)
        #expect(order(of: project, in: state) == ["aaaaaaaa", "xxxxxxxx"])
    }

    // The state file keeps its version. An older Haven does not know the new field and ignores
    // it, and a file of an older Haven has no such field.
    @Test func theStateFileKeepsTheSessionNextToWhichASessionStartedAndReadsAFileWithoutIt() throws {
        var state = state()
        let project = state.projects[0].id
        state.addSession(session("aaaaaaaa", in: project))
        _ = try start("xxxxxxxx", nextTo: "aaaaaaaa", in: &state)

        let stored = try JSONEncoder().encode(state)
        let read = try JSONDecoder().decode(HavenState.self, from: stored)
        var fields = try #require(try JSONSerialization.jsonObject(with: stored) as? [String: Any])
        var sessions = try #require(fields["sessions"] as? [[String: Any]])
        let field = sessions[1]["nextTo"] as? String
        sessions[1]["nextTo"] = nil
        fields["sessions"] = sessions
        let older = try JSONDecoder().decode(HavenState.self, from: JSONSerialization.data(withJSONObject: fields))

        #expect(state.version == HavenState.currentVersion)
        #expect(field == "aaaaaaaa")
        #expect(read.sessions.map(\.nextTo) == [nil, SessionID("aaaaaaaa")])
        #expect(older.sessions.map(\.nextTo) == [nil, nil])
        #expect(sessions[0]["nextTo"] == nil)
    }
}

// The engine with real keepers that start as the haven tool starts them.
struct ToolSessionPlaceEngineTests {
    private func order(of project: UUID, in store: HavenStore) -> [SessionID]? {
        store.state.projects.first { $0.id == project }?.sessionOrder
    }

    @Test func aSessionOfTheToolGoesNextToItsSessionInTheGroupAndKeepsItsFolder() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let shop = try engine.addProject(name: "Shop", folder: haven.folder("user/shop"))
        let group = try engine.addGroup(to: shop.id, name: "PR Reviews")
        let first = try engine.startSession(project: shop.id, group: group.id, program: .terminal, size: haven.size)
        let second = try engine.startSession(project: shop.id, group: group.id, program: .terminal, size: haven.size)
        let outside = try haven.folder("outside")
        var changes: [HavenChange] = []
        engine.onChange = { changes.append($0) }

        let started = try haven.launchKeeper(in: outside, nextTo: first)
        try engine.refresh()

        let stored = try #require(engine.session(started)?.stored)
        #expect(stored.project == shop.id)
        #expect(stored.group == group.id)
        #expect(stored.folder == outside)
        #expect(stored.nextTo == first)
        #expect(order(of: shop.id, in: store) == [first, started, second])
        #expect(haven.storedState()?.projects.first { $0.id == shop.id }?.sessionOrder == [first, started, second])
        // A client shows the new session at its place at once only with the order first.
        #expect(changes == [.projectChanged(shop.id), .sessionChanged(started)])
    }

    @Test func threeSessionsOfTheToolNextToTheSameSessionKeepTheOrderOfTheirStart() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let home = store.state.homeFolderProject.id
        let first = try engine.startSession(project: home, program: .terminal, size: haven.size)
        let last = try engine.startSession(project: home, program: .terminal, size: haven.size)

        // The daemon looks for new keepers one time in a second. So it can find the three in
        // one look or in three.
        let one = try haven.launchKeeper(in: haven.userHome, nextTo: first)
        try engine.refresh()
        let two = try haven.launchKeeper(in: haven.userHome, nextTo: first)
        let three = try haven.launchKeeper(in: haven.userHome, nextTo: first)
        try engine.refresh()

        #expect(order(of: home, in: store) == [first, one, two, three, last])
        #expect(store.state.sessions.filter { $0.nextTo == first }.map(\.id) == [one, two, three])
    }

    // The tool refuses a session that does not run. Between that check and the look of the
    // daemon the session can still end. The new session must then start all the same.
    @Test func aSessionOfTheToolNextToASessionThatEndedGoesToTheProjectOfItsFolder() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let home = store.state.homeFolderProject.id
        let shop = try engine.addProject(name: "Shop", folder: haven.folder("user/shop"))
        let ended = try engine.startSession(project: shop.id, program: .terminal, size: haven.size)
        try engine.endSession(ended)
        #expect(try haven.wait(engine) { !store.state.sessions.contains { $0.id == ended } })
        var changes: [HavenChange] = []
        engine.onChange = { changes.append($0) }

        let started = try haven.launchKeeper(in: haven.userHome, nextTo: ended)
        try engine.refresh()

        let stored = try #require(engine.session(started)?.stored)
        #expect(stored.project == home)
        #expect(stored.nextTo == nil)
        #expect(order(of: home, in: store) == [started])
        #expect(changes == [.sessionChanged(started)])
    }
}

// The real daemon and the real `haven` tool together, as the skill of a user runs the tool.
struct ToolSessionPlaceToolTests {
    private let size = TerminalSize(columns: 80, rows: 24, cellWidth: 8, cellHeight: 17)

    // Runs `haven start` with no terminal and gives the id of the new session.
    private func start(_ arguments: [String], in haven: TestHaven, inside session: SessionID? = nil, folder: String? = nil) throws -> SessionID {
        let tool = Process()
        tool.executableURL = URL(filePath: TestProducts.haven)
        tool.arguments = ["start", "--detached"] + arguments + ["--directory", folder ?? haven.userHome, "--", "/bin/sh"]
        tool.environment = haven.environment
            .merging([HavenVariable.home: haven.paths.home.path(percentEncoded: false)]) { $1 }
            .merging(session.map { [HavenVariable.session: $0.rawValue] } ?? [:]) { $1 }
        let output = Pipe()
        tool.standardOutput = output
        tool.standardError = FileHandle.nullDevice
        tool.standardInput = FileHandle.nullDevice
        try tool.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        tool.waitUntilExit()

        // "Started the session abcd2345." or "Started the session name (abcd2345)."
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines).dropLast().split(separator: " ")
        let id = words.last.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "()")) }
        return try #require(id.flatMap { SessionID($0) }, "The tool gave: \(text)")
    }

    // Two sessions of Portal in a group of the Home folder, with one more session directly in
    // the project.
    private func havenWithAGroup(_ haven: TestHaven, watcher: TestClient) throws -> (project: UUID, group: UUID, first: SessionID, second: SessionID, outside: SessionID) {
        try watcher.send(.watch)
        let home = try #require(try watcher.state()?.projects.first)
        let other = try haven.client("other")
        let request = other.nextRequest()
        try other.send(.addGroup(AddGroup(request: request, project: home.id, name: "PR Reviews")))
        let group = try #require(try other.done(request)?.group)
        var sessions: [SessionID] = []
        for inTheGroup in [true, true, false] {
            let id = try #require(try other.startSession(in: home.id, size: size))
            if inTheGroup {
                let move = other.nextRequest()
                try other.send(.moveSession(MoveSession(request: move, session: id, project: home.id, group: group, before: nil)))
                try #require(try other.done(move) != nil)
            }
            sessions.append(id)
        }
        return (home.id, group, sessions[0], sessions[1], sessions[2])
    }

    private func order(of project: UUID, with count: Int, in watcher: TestClient) throws -> [SessionID]? {
        try watcher.wait { message -> [SessionID]? in
            guard case .projectChanged(let changed) = message, changed.id == project, changed.sessionOrder?.count == count else {
                return nil
            }
            return changed.sessionOrder
        }
    }

    @Test func threeStartsOfTheToolNextToASessionOfAGroupShowInTheOrderOfTheirStart() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let watcher = try haven.client("watcher")
        let place = try havenWithAGroup(haven, watcher: watcher)

        let one = try start(["--next-to", place.first.rawValue, "--name", "pr-1"], in: haven)
        let two = try start(["--next-to", place.first.rawValue, "--name", "pr-2"], in: haven)
        let three = try start(["--next-to", place.first.rawValue, "--name", "pr-3"], in: haven)

        let order = try #require(try order(of: place.project, with: 6, in: watcher))
        #expect(order.filter { $0 != place.outside } == [place.first, one, two, three, place.second])
        for id in [one, two, three] {
            let session = try #require(try watcher.session(id))
            #expect(session.project == place.project)
            #expect(session.group == place.group)
        }
    }

    // The skill of a user removes `HAVEN_SESSION` and gives the calling session with the option.
    // A start with the variable and no option must give the same place.
    @Test func aPlainStartInsideASessionGivesTheSamePlaceAsTheOption() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let watcher = try haven.client("watcher")
        let place = try havenWithAGroup(haven, watcher: watcher)

        let withTheVariable = try start([], in: haven, inside: place.first)
        let withTheOption = try start(["--next-to", place.first.rawValue], in: haven)

        let order = try #require(try order(of: place.project, with: 5, in: watcher))
        #expect(order.filter { $0 != place.outside } == [place.first, withTheVariable, withTheOption, place.second])
        #expect(try watcher.session(withTheVariable)?.group == place.group)
        #expect(try watcher.session(withTheOption)?.group == place.group)
    }

    @Test func aStartOutsideASessionWithNoOptionStillGoesToTheEndOfTheProjectOfItsFolder() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let watcher = try haven.client("watcher")
        _ = try havenWithAGroup(haven, watcher: watcher)
        let shop = try #require(try haven.client("other").addProject("Shop", folder: haven.folder("user/shop")))
        let inTheShop = try haven.folder("user/shop/web")

        let first = try start([], in: haven, folder: inTheShop)
        let second = try start([], in: haven, folder: inTheShop)

        #expect(try watcher.session(first)?.project == shop)
        #expect(try watcher.session(second)?.group == nil)
        let later = try haven.client("later")
        try later.send(.watch)
        #expect(try later.state()?.projects.first { $0.id == shop }?.sessionOrder == [first, second])
    }
}
