import Foundation
import Testing
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenWire

struct HavenStoreTests {
    private let folder = URL(filePath: NSTemporaryDirectory(), directoryHint: .isDirectory)
        .appending(path: "haven-store-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)

    private var stateFile: URL { folder.appending(path: "state.json") }

    private func store() throws -> HavenStore {
        try HavenStore(folder: folder, havenName: "Test Mac", homeFolder: "/Users/someone")
    }

    private func session(in store: HavenStore, startedAt: Date = .now) -> StoredSession {
        StoredSession(id: .random(), project: store.state.homeFolderProject.id, program: .terminal, command: [], folder: "/Users/someone", startedAt: startedAt)
    }

    private func permissions(of file: URL) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false))[.posixPermissions] as? Int
    }

    @Test func theFirstStartMakesTheStateWithTheHomeFolder() throws {
        defer { try? FileManager.default.removeItem(at: folder) }

        let store = try store()

        #expect(store.state.projects.map(\.name) == ["Home folder"])
        #expect(FileManager.default.fileExists(atPath: stateFile.path(percentEncoded: false)))
        #expect(try permissions(of: stateFile) == 0o600)
        #expect(try permissions(of: folder) == 0o700)
    }

    @Test func aChangeIsStillThereAfterANewStart() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try store()
        let project = try first.update { try $0.addProject(name: "Shop", folder: "/tmp") }
        var running = session(in: first)
        running.setTitle("FCT-12")
        first.updateWithoutError { $0.addSession(running) }

        let second = try store()

        #expect(second.state == first.state)
        #expect(second.state.projects.last == project)
        #expect(second.state.sessions.first?.name == "FCT-12")
        #expect(second.state.haven.id == first.state.haven.id)
    }

    @Test func aFileThatCannotBeReadStaysUnderADifferentName() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: stateFile)

        let store = try HavenStore(folder: folder, havenName: "Test Mac", homeFolder: "/Users/someone", now: Date(timeIntervalSince1970: 1_800_000_000))

        let aside = folder.appending(path: "state.unreadable-1800000000.json")
        #expect(store.state.projects.map(\.name) == ["Home folder"])
        #expect(try String(contentsOf: aside, encoding: .utf8) == "not json")
    }

    @Test func aFileOfANewerVersionStopsTheStart() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"version": 99, "other": true}"#.utf8).write(to: stateFile)

        #expect(throws: StoreError.newerVersion(99)) {
            _ = try store()
        }
        #expect(try String(contentsOf: stateFile, encoding: .utf8).contains("99"))
    }

    @Test func aChangeThatFailsLeavesTheStateAsItWas() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try store()
        let before = store.state

        #expect(throws: StateError.emptyName) {
            try store.update { state in
                try state.addProject(name: "Shop", folder: "/tmp")
                try state.addProject(name: "", folder: "/private")
            }
        }

        #expect(store.state == before)
    }

    @Test func aChangeThatWaitsIsInTheFileAfterTheNextSave() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try store()
        let running = session(in: first)
        first.updateWithoutError { $0.addSession(running) }

        try first.update(savingLater: true) { try $0.changeSession(running.id) { $0.setTitle("FCT-12") } }
        let beforeTheSave = try store().state.sessions.first?.name
        try first.saveIfNeeded()
        let afterTheSave = try store().state.sessions.first?.name

        #expect(first.state.sessions.first?.name == "FCT-12")
        #expect(beforeTheSave == nil)
        #expect(afterTheSave == "FCT-12")
    }

    @Test func anEndedSessionLeavesTheStateAndGoesToTheHistory() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try store()
        var running = session(in: store)
        running.setTitle("FCT-12")
        store.updateWithoutError { $0.addSession(running) }
        let end = Date(timeIntervalSince1970: 1_800_000_000)

        try store.endSession(running.id, at: end, exit: ProgramExit(code: 0, signal: nil))

        let ended = try #require(store.endedSessions().first)
        #expect(store.state.sessions.isEmpty)
        #expect(ended.id == running.id)
        #expect(ended.name == "FCT-12")
        #expect(ended.endedAt == end)
        #expect(ended.exit == ProgramExit(code: 0, signal: nil))
        #expect(try permissions(of: folder.appending(path: "ended-sessions.jsonl")) == 0o600)
    }

    @Test func theHistoryKeepsEachEndedSessionAfterANewStart() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try store()
        let sessions = [session(in: first), session(in: first), session(in: first)]
        for session in sessions {
            first.updateWithoutError { $0.addSession(session) }
            try first.endSession(session.id, at: .now, exit: nil)
        }

        let second = try store()

        #expect(second.endedSessions().map(\.id) == sessions.map(\.id))
    }

    @Test func oldEndedSessionsLeaveTheHistory() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try store()
        let old = session(in: store)
        let recent = session(in: store)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for session in [old, recent] {
            store.updateWithoutError { $0.addSession(session) }
        }
        try store.endSession(old.id, at: now.addingTimeInterval(-31 * 24 * 3600), exit: nil)
        try store.endSession(recent.id, at: now.addingTimeInterval(-29 * 24 * 3600), exit: nil)

        let removed = try store.removeEndedSessions { session in
            session.endedAt.map { now.timeIntervalSince($0) > 30 * 24 * 3600 } ?? false
        }

        #expect(removed.map(\.id) == [old.id])
        #expect(store.endedSessions().map(\.id) == [recent.id])
    }
}

private extension HavenStore {
    func updateWithoutError(_ change: (inout HavenState) -> Void) {
        try? update { change(&$0) }
    }
}
