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

    private func session(in store: HavenStore, program: SessionProgram = .claudeCode, startedAt: Date = .now) -> StoredSession {
        StoredSession(id: .random(), project: store.state.homeFolderProject.id, program: program, command: [], folder: "/Users/someone", startedAt: startedAt)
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

    @Test func aHomeFolderWithANewNameIsThereAfterANewStart() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try store()
        try first.update { try $0.addProject(name: "Shop", folder: "/tmp") }

        let second = try HavenStore(folder: folder, havenName: "Test Mac", homeFolder: "/Users/new-name/")
        try second.saveIfNeeded()

        #expect(second.state.homeFolderProject.folder == "/Users/new-name")
        #expect(second.state.homeFolderProject.id == first.state.homeFolderProject.id)
        #expect(second.state.projects.last == first.state.projects.last)
        #expect(try String(contentsOf: stateFile, encoding: .utf8).contains("new-name"))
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

    @Test func aFileOfAnOlderVersionGetsTheNewVersionWithoutAChange() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try store()
        let newFile = try String(contentsOf: stateFile, encoding: .utf8)
        let oldFile = newFile.replacingOccurrences(of: "\"version\" : \(HavenState.currentVersion)", with: "\"version\" : 4")
        try #require(oldFile != newFile)
        try oldFile.write(to: stateFile, atomically: true, encoding: .utf8)

        try store().saveIfNeeded()

        #expect(try String(contentsOf: stateFile, encoding: .utf8) == newFile)
    }

    @Test func aFileOfAnOlderVersionGetsTheNewVersionAtTheNextChange() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try store()
        let newFile = try String(contentsOf: stateFile, encoding: .utf8)
        let oldFile = newFile.replacingOccurrences(of: "\"version\" : \(HavenState.currentVersion)", with: "\"version\" : 1")
        try #require(oldFile != newFile)
        try oldFile.write(to: stateFile, atomically: true, encoding: .utf8)
        let store = try store()

        try store.update { try $0.addProject(name: "Shop", folder: "/tmp") }

        #expect(try String(contentsOf: stateFile, encoding: .utf8).contains("\"version\" : \(HavenState.currentVersion)"))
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

    @Test func aChangeThatTheFileDoesNotGetLeavesTheStateAsItWas() throws {
        let path = folder.path(percentEncoded: false)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path)
            try? FileManager.default.removeItem(at: folder)
        }
        let store = try store()
        let before = store.state
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: path)

        #expect(throws: (any Error).self) {
            try store.update { try $0.renameHaven(to: "Office Mac") }
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path)

        #expect(store.state == before)
        #expect(try String(contentsOf: stateFile, encoding: .utf8).contains("Test Mac"))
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

    @Test func aTerminalThatEndsOrThatHavenLostLeavesNoHistory() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try store()
        let ended = session(in: store, program: .terminal)
        let lost = session(in: store, program: .terminal)
        for session in [ended, lost] {
            store.updateWithoutError { $0.addSession(session) }
        }

        let endedLine = try store.endSession(ended.id, at: .now, exit: ProgramExit(code: 1, signal: nil, requested: false))
        let lostLine = try store.endSession(lost.id, at: .now, exit: nil)

        #expect(endedLine == nil)
        #expect(lostLine == nil)
        #expect(store.state.sessions.isEmpty)
        #expect(store.endedSessions().isEmpty)
    }

    @Test func aCrashedTerminalStaysInTheHistoryUntilTheUserClosesIt() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try store()
        let crashed = session(in: store, program: .terminal)
        store.updateWithoutError { $0.addSession(crashed) }
        try store.endSession(crashed.id, at: .now, exit: ProgramExit(code: nil, signal: SIGSEGV, requested: false))
        let beforeTheClose = store.endedSessions().map(\.id)

        let closed = try store.closeEndedSession(crashed.id, at: .now)

        #expect(beforeTheClose == [crashed.id])
        #expect(closed == nil)
        #expect(store.endedSessions().isEmpty)
    }

    @Test func aCloseKeepsALineOfTheHistoryThatThisVersionCannotRead() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try store()
        let crashed = session(in: store, program: .terminal)
        store.updateWithoutError { $0.addSession(crashed) }
        try store.endSession(crashed.id, at: .now, exit: ProgramExit(code: nil, signal: SIGSEGV, requested: false))
        let historyFile = folder.appending(path: "ended-sessions.jsonl")
        let unknownLine = #"{"id":"zzzzzzzz","program":"a_program_of_a_newer_haven"}"#
        let handle = try FileHandle(forWritingTo: historyFile)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((unknownLine + "\n").utf8))
        try handle.close()

        try store.closeEndedSession(crashed.id, at: .now)

        #expect(try String(contentsOf: historyFile, encoding: .utf8) == unknownLine + "\n")
    }

    @Test func aClosedSessionOfClaudeCodeStaysInTheHistory() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try store()
        let lost = session(in: store)
        store.updateWithoutError { $0.addSession(lost) }
        try store.endSession(lost.id, at: .now, exit: nil)
        let close = Date(timeIntervalSince1970: 1_800_000_000)

        let closed = try store.closeEndedSession(lost.id, at: close)

        #expect(closed?.closedAt == close)
        #expect(store.endedSessions().map(\.closedAt) == [close])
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
