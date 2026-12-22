import Foundation
import HavenTestSupport
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenWire

// The folder with the files of a session and the setting "Remove files", through the real daemon.
struct SessionFilesTests {
    private struct Running {
        let haven: TestHaven
        let daemon: Process
        let app: TestClient
        let session: SessionID

        init() throws {
            haven = try TestHaven()
            daemon = try haven.startDaemon()
            app = try haven.client("Haven", app: .havenApp)
            try app.send(.watch)
            let project = try #require(try app.state()?.projects.first)
            session = try #require(try app.startSession(in: project.id, size: haven.size))
        }

        func cleanUp() {
            haven.stop(daemon)
            haven.cleanUp()
        }

        func sendAFile() throws -> String {
            let request = app.nextRequest()
            try app.send(.storeFile(StoreFile(request: request, file: UUID(), name: "image.png", bytes: Data("image".utf8), isLast: true, session: session)))
            return try #require(try app.done(request)?.path)
        }

        func crashTheSession() throws {
            try haven.type("kill -SEGV $$\r", in: session)
            _ = try #require(try app.session(session) { $0.isEnded })
        }

        func choose(_ removal: FileRemoval) throws {
            let request = app.nextRequest()
            try app.send(.changeSettings(ChangeSettings(request: request, settings: SentSettings(removesFiles: removal))))
            _ = try #require(try app.done(request))
        }
    }

    private func folder(of session: SessionID, in haven: TestHaven) -> URL {
        haven.paths.files.appending(path: session.rawValue, directoryHint: .isDirectory)
    }

    private func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }

    @Test func theClientsKnowTheFolderOfASessionFromItsFirstFile() throws {
        let test = try Running()
        defer { test.cleanUp() }
        let before = try test.app.session(test.session)?.filesFolder

        let path = try test.sendAFile()

        let folder = URL(filePath: path).deletingLastPathComponent()
        #expect(before == nil)
        #expect(folder.lastPathComponent == test.session.rawValue)
        #expect(try test.app.session(test.session) { $0.filesFolder != nil }?.filesFolder.map { "\($0)/" } == folder.path(percentEncoded: false))
        let other = try test.haven.client()
        try other.send(.watch)
        #expect(try other.state()?.sessions.first { $0.id == test.session }?.filesFolder.map { "\($0)/" } == folder.path(percentEncoded: false))
    }

    @Test func aFileForASessionThatIsGoneGivesTheReason() throws {
        let test = try Running()
        defer { test.cleanUp() }
        let request = test.app.nextRequest()

        try test.app.send(.storeFile(StoreFile(request: request, file: UUID(), name: "image.png", bytes: Data("image".utf8), isLast: true, session: SessionID.random())))

        #expect(try test.app.failure(request)?.reason == "This session no longer exists.")
        #expect(!exists(test.haven.paths.files.path(percentEncoded: false)))
    }

    // A crashed session stays in the lists. The clients must know that its files are gone.
    @Test func rightAwayRemovesTheFilesOfAnEndedSessionAndTellsTheClients() throws {
        let test = try Running()
        defer { test.cleanUp() }
        let path = try test.sendAFile()
        try test.crashTheSession()
        let atTheEnd = try test.app.session(test.session) { $0.isEnded }?.filesFolder

        try test.choose(.rightAway)
        try test.choose(.rightAway)

        #expect(atTheEnd != nil)
        #expect(!exists(path))
        #expect(try test.app.session(test.session) { $0.isEnded && $0.filesFolder == nil } != nil)
    }

    @Test func rightAwayKeepsTheFilesOfARunningSession() throws {
        let test = try Running()
        defer { test.cleanUp() }
        let path = try test.sendAFile()

        try test.choose(.rightAway)
        try test.choose(.rightAway)

        #expect(exists(path))
    }

    @Test func aNewStartOfHavenRemovesTheOldFoldersAndKeepsThatOfARunningSession() throws {
        let test = try Running()
        defer { test.cleanUp() }
        let path = try test.sendAFile()
        let ended = folder(of: SessionID.random(), in: test.haven)
        let endedAWhileAgo = Date.now.addingTimeInterval(-8 * 24 * 60 * 60)
        try FileManager.default.createDirectory(at: ended, withIntermediateDirectories: true)
        for folder in [ended, folder(of: test.session, in: test.haven)] {
            let mark = folder.appending(path: ReceivedFiles.markOfTheEnd).path(percentEncoded: false)
            FileManager.default.createFile(atPath: mark, contents: nil)
            try FileManager.default.setAttributes([.modificationDate: endedAWhileAgo], ofItemAtPath: mark)
        }

        kill(test.daemon.processIdentifier, SIGKILL)
        _ = try test.haven.wait { !test.daemon.isRunning }
        let restarted = try test.haven.startDaemon()
        defer { test.haven.stop(restarted) }

        #expect(try test.haven.wait { !exists(ended.path(percentEncoded: false)) })
        #expect(exists(path))
    }

    // MARK: - The setting

    @Test func aNewHavenAndAStateFileOfBeforeTheSettingRemoveTheFilesAfterSevenDays() throws {
        let state = HavenState(havenName: "Test Mac", homeFolder: "/Users/someone")
        var fields = try #require(try JSONSerialization.jsonObject(with: try JSONEncoder().encode(state)) as? [String: Any])
        var settings = try #require(fields["settings"] as? [String: Any])
        settings["removesFiles"] = nil
        fields["settings"] = settings

        let older = try JSONDecoder().decode(HavenState.self, from: try JSONSerialization.data(withJSONObject: fields))

        #expect(state.settings.removesFiles == .afterSevenDays)
        #expect(older.settings.removesFiles == .afterSevenDays)
    }

    @Test func aChoiceOfANewerHavenKeepsTheFiles() throws {
        let stored = Data("{\"keepsMacAwake\":true,\"removesFiles\":\"after_1_year\"}".utf8)

        #expect(try JSONDecoder().decode(HavenSettings.self, from: stored).removesFiles == .never)
    }

    @Test func aClientOfBeforeTheSettingDoesNotChangeIt() throws {
        let test = try Running()
        defer { test.cleanUp() }
        try test.choose(.afterThirtyDays)
        let request = test.app.nextRequest()

        try test.app.send(.changeSettings(ChangeSettings(request: request, settings: SentSettings(keepsMacAwake: false, sendsNotifications: true, sendsCrashReports: true))))
        _ = try test.app.done(request)

        #expect(test.haven.storedState()?.settings == HavenSettings(keepsMacAwake: false, removesFiles: .afterThirtyDays))
    }

    @Test func aDeviceCannotChangeTheSetting() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let paired = try test.pair()
        let request = paired.client.nextRequest()

        try paired.client.send(.changeSettings(ChangeSettings(request: request, settings: SentSettings(keepsMacAwake: false, removesFiles: .rightAway))))
        _ = try paired.client.done(request)

        #expect(test.haven.storedState()?.settings == HavenSettings(keepsMacAwake: false, removesFiles: .afterSevenDays))
    }
}
