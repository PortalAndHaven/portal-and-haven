import Darwin
import Foundation
import HavenTestSupport
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenNoise
@testable import HavenWire

// The notes between the real daemon and a client that acts as the Haven app. The daemon waits 5
// seconds before a note. So a test that gets a note takes that time.
struct NoteLinkTests {
    private func report(_ state: ReportedState, for id: SessionID, text: String? = nil, from tool: TestClient) throws {
        let request = tool.nextRequest()
        try tool.send(.report(SessionReport(request: request, session: id, state: state, tool: "claude-code", text: text, at: .now)))
        _ = try #require(try tool.done(request))
    }

    // An answer to this request shows that the client got each message that Haven sent before it.
    private func settings(of client: TestClient) throws -> HavenSettings? {
        let request = client.nextRequest()
        try client.send(.settingsRequest(SettingsRequest(request: request)))
        return try client.wait { message -> HavenSettings? in
            guard case .settings(let answer) = message, answer.request == request else {
                return nil
            }
            return answer.settings
        }
    }

    private func change(_ settings: HavenSettings, with client: TestClient) throws {
        let request = client.nextRequest()
        try client.send(.changeSettings(ChangeSettings(request: request, settings: settings)))
        _ = try #require(try client.done(request))
    }

    // Portal for the Mac gets no notes, so no name of a session goes to iCloud for it.
    @Test func withoutAnIPhoneOrAnIPadNoNoteGoesToICloud() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        try haven.pairADevice(.mac)
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let app = try haven.client("Haven", app: .havenApp, writesNotes: true)
        let tool = try haven.client("haven report", app: .tool)
        try app.send(.watch)
        let home = try #require(try app.state()?.projects.first)
        let session = try #require(try app.startSession(in: home.id, size: haven.size))
        let clean = try #require(try app.noteRequest(.keepOnly))
        try app.send(.noteAnswer(NoteAnswer(request: clean.request, result: .deleted)))

        try report(.needsInput, for: session, from: tool)

        #expect(try app.noteRequest(.write, seconds: 7) == nil)
        #expect(haven.storedState()?.settings.sendsNotifications == true)
    }

    @Test(arguments: [(DeviceKind.iPhone, true, true), (.iPad, true, true), (.mac, true, false), (.iPhone, false, false)])
    func theNotesNeedTheSwitchAndADeviceThatReadsThem(kind: DeviceKind, isOn: Bool, sendsNotes: Bool) {
        var state = HavenState(havenName: "Test Mac", homeFolder: "/Users/someone")
        state.settings.sendsNotifications = isOn
        #expect(!state.sendsNotes)

        state.addDevice(name: "Device", kind: kind, publicKey: NoisePrivateKey().publicKey, at: .now)

        #expect(state.sendsNotes == sendsNotes)
    }

    @Test func theHavenAppWritesAndDeletesTheNoteOfASessionThatNoWindowShows() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        try haven.pairADevice()
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let app = try haven.client("Haven", app: .havenApp, writesNotes: true)
        let olderApp = try haven.client("Haven of before the notes", app: .havenApp)
        let portal = try haven.client("Portal", writesNotes: true)
        let tool = try haven.client("haven report", app: .tool)
        try app.send(.watch)
        let home = try #require(try app.state()?.projects.first)
        let shown = try #require(try app.startSession(in: home.id, size: haven.size))
        let unseen = try #require(try app.startSession(in: home.id, size: haven.size))
        let window = try KeeperConnection.open(session: shown, throughDaemon: haven.paths.daemonSocket, hello: Hello(kind: .terminal, size: haven.size))
        _ = try #require(try app.session(shown) { $0.windows == 1 })
        let clean = try #require(try app.noteRequest(.keepOnly))
        try app.send(.noteAnswer(NoteAnswer(request: clean.request, result: .deleted)))

        try report(.needsInput, for: shown, text: "Run the database migration?", from: tool)
        let reportedAt = ContinuousClock.now
        try report(.needsInput, for: unseen, text: "Run the database migration?", from: tool)
        let write = try #require(try app.noteRequest(.write, seconds: 20))
        let waited = ContinuousClock.now - reportedAt
        try app.send(.noteAnswer(NoteAnswer(request: write.request, result: .written)))
        try report(.working, for: unseen, from: tool)
        let delete = try #require(try app.noteRequest(.delete))
        try app.send(.noteAnswer(NoteAnswer(request: delete.request, result: .deleted)))
        _ = try settings(of: app)
        _ = try settings(of: olderApp)
        _ = try settings(of: portal)

        let note = try #require(write.note)
        #expect(clean.kept == [])
        #expect(waited >= .seconds(4))
        #expect(note.session == unseen)
        #expect(note.kind == .needsInput)
        #expect(note.haven == app.haven)
        #expect(note.project == home.name)
        #expect(note.program == "Terminal")
        #expect(!String(decoding: LinkFrame.encode(.noteRequest(write)), as: UTF8.self).contains("database migration"))
        #expect(delete.id == note.id)
        #expect(app.noteRequests.map(\.action) == [.keepOnly, .write, .delete])
        #expect(olderApp.noteRequests.isEmpty)
        #expect(portal.noteRequests.isEmpty)
        #expect(window.session.id == shown)
    }

    @Test func aWindowThatNobodyCanSeeDoesNotCountAndTheWindowOfADifferentDeviceDoes() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let haven = test.haven
        let paired = try test.pair()
        let app = try haven.client("Haven", app: .havenApp, writesNotes: true)
        let portal = try haven.client("Portal")
        let tool = try haven.client("haven report", app: .tool)
        try app.send(.watch)
        let home = try #require(try app.state()?.projects.first)
        let left = try #require(try app.startSession(in: home.id, size: haven.size))
        let onTwoMacs = try #require(try app.startSession(in: home.id, size: haven.size))
        let hello = Hello(kind: .terminal, size: haven.size)
        let windows = [
            try KeeperConnection.open(session: left, throughDaemon: haven.paths.daemonSocket, hello: hello),
            try KeeperConnection.open(session: onTwoMacs, throughDaemon: haven.paths.daemonSocket, hello: hello),
            try KeeperConnection.open(session: onTwoMacs, through: .device(paired.route), hello: hello)
        ]
        _ = try #require(try app.session(left) { $0.windows == 1 })
        _ = try #require(try app.session(onTwoMacs) { $0.windows == 2 })
        let clean = try #require(try app.noteRequest(.keepOnly))
        try app.send(.noteAnswer(NoteAnswer(request: clean.request, result: .deleted)))
        let notedSessions = { app.noteRequests.filter { $0.action == .write }.compactMap(\.note?.session) }

        try report(.needsInput, for: left, from: tool)
        try report(.needsInput, for: onTwoMacs, from: tool)
        try portal.send(.unwatchedWindows(UnwatchedWindows(sessions: [left, onTwoMacs], unusedFor: 1e300)))
        let write = try #require(try app.noteRequest(.write, seconds: 20))
        try app.send(.noteAnswer(NoteAnswer(request: write.request, result: .written)))
        Thread.sleep(forTimeInterval: 1.5)
        _ = try settings(of: app)
        let whileTheOtherMacIsInUse = notedSessions()
        try paired.client.send(.unwatchedWindows(UnwatchedWindows(sessions: [onTwoMacs], unusedFor: 120)))
        let second = try app.wait(seconds: 20) { message -> NoteRequest? in
            guard case .noteRequest(let request) = message, request.action == .write, request != write else {
                return nil
            }
            return request
        }

        #expect(portal.connection.welcome.knowsUnwatchedWindows == true)
        #expect(paired.client.connection.welcome.knowsUnwatchedWindows == true)
        #expect(whileTheOtherMacIsInUse == [left])
        #expect(second?.note?.session == onTwoMacs)
        #expect(windows.count == 3)
    }

    @Test func theHavenAppGetsTheNextRequestAfterItsAnswerToTheOneBefore() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        try haven.pairADevice()
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let app = try haven.client("Haven", app: .havenApp, writesNotes: true)
        let tool = try haven.client("haven report", app: .tool)
        try app.send(.watch)
        let home = try #require(try app.state()?.projects.first)
        let one = try #require(try app.startSession(in: home.id, size: haven.size))
        let other = try #require(try app.startSession(in: home.id, size: haven.size))
        let clean = try #require(try app.noteRequest(.keepOnly))
        try app.send(.noteAnswer(NoteAnswer(request: clean.request, result: .deleted)))
        let writeAfter = { (first: NoteRequest, seconds: Double) in
            try app.wait(seconds: seconds) { message -> NoteRequest? in
                guard case .noteRequest(let request) = message, request.action == .write, request != first else {
                    return nil
                }
                return request
            }
        }

        try report(.needsInput, for: one, from: tool)
        try report(.needsInput, for: other, from: tool)
        let firstWrite = try #require(try app.noteRequest(.write, seconds: 20))
        let beforeTheAnswer = try writeAfter(firstWrite, 2)
        try app.send(.noteAnswer(NoteAnswer(request: firstWrite.request, result: .written)))
        let afterTheAnswer = try #require(try writeAfter(firstWrite, 10))

        #expect(beforeTheAnswer == nil)
        #expect(Set([firstWrite.note?.session, afterTheAnswer.note?.session]) == [one, other])
    }

    @Test func withTheSwitchOffTheHavenAppGetsNoRequestForANote() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        try haven.pairADevice(.iPad)
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let app = try haven.client("Haven", app: .havenApp, writesNotes: true)
        let tool = try haven.client("haven report", app: .tool)
        try app.send(.watch)
        let home = try #require(try app.state()?.projects.first)
        let withTheSwitchOff = try #require(try app.startSession(in: home.id, size: haven.size))
        let withTheSwitchOn = try #require(try app.startSession(in: home.id, size: haven.size))
        let clean = try #require(try app.noteRequest(.keepOnly))
        try app.send(.noteAnswer(NoteAnswer(request: clean.request, result: .deleted)))

        try change(HavenSettings(sendsNotifications: false), with: app)
        try report(.done, for: withTheSwitchOff, from: tool)
        try change(HavenSettings(sendsNotifications: true), with: app)
        try report(.done, for: withTheSwitchOn, from: tool)
        let write = try #require(try app.noteRequest(.write, seconds: 20))

        #expect(write.note?.session == withTheSwitchOn)
        #expect(write.note?.kind == .done)
        #expect(app.noteRequests.filter { $0.action == .write }.count == 1)
        #expect(haven.storedState()?.settings.sendsNotifications == true)
    }

    @Test func aClientThatDoesNotWriteNotesLosesItsConnectionWhenItAnswersARequestForANote() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let portal = try haven.client("Portal")

        try portal.send(.noteAnswer(NoteAnswer(request: 1, result: .written)))

        #expect(throws: ConnectionError.closed) {
            _ = try portal.connection.nextMessage(timeout: 5000)
        }
    }

    @Test func aDeviceCannotTurnOffTheNotificationsOfHaven() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let paired = try test.pair()

        try change(HavenSettings(awakeTime: .never, sendsNotifications: false), with: paired.client)

        #expect(test.haven.storedState()?.settings == HavenSettings(awakeTime: .never, sendsNotifications: true))
    }

    @Test func anAppOfBeforeTheNotificationsDoesNotTurnThemOnAgain() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let app = try haven.client("Haven of before the notifications", app: .havenApp)
        try change(HavenSettings(sendsNotifications: false), with: app)

        let request = app.nextRequest()
        try app.send(.changeSettings(ChangeSettings(request: request, settings: SentSettings(keepsMacAwake: false))))
        _ = try #require(try app.done(request))

        #expect(haven.storedState()?.settings == HavenSettings(awakeTime: .never, sendsNotifications: false))
        #expect(try settings(of: app) == HavenSettings(awakeTime: .never, sendsNotifications: false))
    }

    @Test func aStateFileOfBeforeTheNotificationsHasTheSwitchOn() throws {
        let stored = try JSONEncoder().encode(HavenState(havenName: "Test Mac", homeFolder: "/Users/someone"))
        var fields = try #require(try JSONSerialization.jsonObject(with: stored) as? [String: Any])
        var settings = try #require(fields["settings"] as? [String: Any])
        settings["sendsNotifications"] = nil
        fields["settings"] = settings
        let withoutTheSwitch = try JSONSerialization.data(withJSONObject: fields)

        let state = try JSONDecoder().decode(HavenState.self, from: withoutTheSwitch)

        #expect(state.settings.sendsNotifications)
    }

    private func notedName(of stored: StoredSession) -> String? {
        let state = HavenState(havenName: "Test Mac", homeFolder: "/Users/someone")
        return LinkServer.noted(EngineSession(stored: stored, live: nil, activity: nil), in: state).name
    }

    @Test func theNoteOfAPlainTerminalHasOnlyANameThatTheUserTyped() {
        var titled = StoredSession(id: .random(), project: UUID(), program: .terminal, command: [], folder: "/Users/someone", startedAt: .now)
        titled.setTitle("mysql -u root -pSECRET")
        var renamed = titled
        renamed.rename(to: "Database")
        var renamedWithTheSwitchOn = renamed
        renamedWithTheSwitchOn.letTheProgramChangeTheName(true)

        #expect(notedName(of: titled) == nil)
        #expect(notedName(of: renamed) == "Database")
        #expect(renamedWithTheSwitchOn.name == "mysql -u root -pSECRET")
        #expect(notedName(of: renamedWithTheSwitchOn) == "Database")
    }

    @Test func theNoteOfASessionOfAnAIToolHasTheNameThatAListShows() {
        var startedAsTheTool = StoredSession(id: .random(), project: UUID(), program: .claudeCode, command: ["claude"], folder: "/Users/someone", startedAt: .now)
        startedAsTheTool.setTitle("TT-12 fix the login")
        var withAToolThatReports = StoredSession(id: .random(), project: UUID(), program: .terminal, command: [], folder: "/Users/someone", startedAt: .now)
        withAToolThatReports.tool = "claude-code"
        withAToolThatReports.setTitle("TT-12 fix the login")

        #expect(notedName(of: startedAsTheTool) == "TT-12 fix the login")
        #expect(notedName(of: withAToolThatReports) == "TT-12 fix the login")
    }
}
