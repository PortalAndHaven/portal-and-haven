import Foundation
import HavenTestSupport
@testable import HavenClient
@testable import HavenCore
@testable import HavenLink
@testable import HavenNoise
@testable import HavenWire

// A client of the daemon for a test. It keeps each message that it gets. So a test can look for a
// message that arrived before the test asked for it.
final class TestClient {
    let connection: DaemonConnection
    private(set) var received: [LinkMessage] = []
    private var lastRequest = 0

    // Without `followsTemplates`, the client is a Portal of before the templates. With
    // `writesNotes` the client says that it can write a note to iCloud, as the Haven app does.
    // Without `followsColorsAndFont`, the client is a Portal of before the themes of Portal.
    init(socket: URL, hello: LinkHello) throws {
        connection = try DaemonConnection.open(socket: socket, hello: hello)
    }

    init(socket: URL, name: String, app: ClientApp = .portal, followsTemplates: Bool = false, writesNotes: Bool = false, followsColorsAndFont: Bool = false, followsAwake: Bool = false, followsProjectOrder: Bool = false) throws {
        let hello = LinkHello(client: app, name: name, followsTemplates: followsTemplates ? true : nil, writesNotes: writesNotes ? true : nil, followsColorsAndFont: followsColorsAndFont ? true : nil, followsAwake: followsAwake ? true : nil, followsProjectOrder: followsProjectOrder ? true : nil)
        connection = try DaemonConnection.open(socket: socket, hello: hello)
    }

    // Without `knowsSharing`, the client is a Portal of before the sharing.
    init(route: DeviceRoute, name: String, kind: DeviceKind = .iPhone, knowsSharing: Bool = true) throws {
        connection = try DaemonConnection.open(route: .device(route), hello: LinkHello(client: .portal, name: name, device: kind, knowsSharing: knowsSharing ? true : nil))
    }

    // Portal on a new device. It returns after the user confirmed the device at the Mac.
    init(pairingWith invitation: PairingInvitation, key: NoisePrivateKey, name: String, kind: DeviceKind = .iPhone) throws {
        connection = try DaemonConnection.pair(with: invitation, key: key, name: name, device: kind, timeout: 10_000)
    }

    var haven: HavenInfo { connection.haven }

    func send(_ message: LinkMessage) throws {
        try connection.send(message)
    }

    func nextRequest() -> Int {
        lastRequest += 1
        return lastRequest
    }

    // The first message that `match` accepts, of the messages that arrived or that arrive in the
    // given time. `start` leaves out the messages before that position in `received`. Nil when no
    // such message arrives.
    func wait<Value>(seconds: Double = 10, from start: Int = 0, for match: (LinkMessage) -> Value?) throws -> Value? {
        let deadline = Date.now.addingTimeInterval(seconds)
        var checked = min(start, received.count)
        while true {
            for message in received[checked...] {
                if let value = match(message) {
                    return value
                }
            }
            checked = received.count

            let left = deadline.timeIntervalSinceNow
            guard left > 0 else {
                return nil
            }
            do {
                received.append(try connection.nextMessage(timeout: Int32(max(1, left * 1000))))
            } catch ConnectionError.noAnswer {
                return nil
            }
        }
    }

    func state() throws -> LinkState? {
        try wait { message -> LinkState? in
            guard case .state(let state) = message else {
                return nil
            }
            return state
        }
    }

    func done(_ request: Int) throws -> LinkDone? {
        try wait { message -> LinkDone? in
            guard case .done(let done) = message, done.request == request else {
                return nil
            }
            return done
        }
    }

    func failure(_ request: Int) throws -> LinkFailure? {
        try wait { message -> LinkFailure? in
            guard case .failed(let failure) = message, failure.request == request else {
                return nil
            }
            return failure
        }
    }

    // The first report of the session that `match` accepts.
    func session(_ id: SessionID, seconds: Double = 10, from start: Int = 0, where match: (SessionSummary) -> Bool = { _ in true }) throws -> SessionSummary? {
        try wait(seconds: seconds, from: start) { message -> SessionSummary? in
            guard case .sessionChanged(let session) = message, session.id == id, match(session) else {
                return nil
            }
            return session
        }
    }

    func removal(of id: SessionID) throws -> LinkRemoval? {
        try wait { message -> LinkRemoval? in
            guard case .removed(let removal) = message, removal.sessions.contains(id) else {
                return nil
            }
            return removal
        }
    }

    func programRuns(in id: SessionID) throws -> Bool? {
        let request = nextRequest()
        try send(.programCheck(ProgramCheck(request: request, session: id)))
        return try wait { message -> Bool? in
            guard case .programChecked(let check) = message, check.request == request else {
                return nil
            }
            return check.programRuns
        }
    }

    func reports(of id: SessionID) -> [SessionSummary] {
        received.compactMap { message in
            guard case .sessionChanged(let session) = message, session.id == id else {
                return nil
            }
            return session
        }
    }

    func addProject(_ name: String, folder: String) throws -> UUID? {
        let request = nextRequest()
        try send(.addProject(AddProject(request: request, name: name, folder: folder)))
        return try done(request)?.project
    }

    func startSession(in project: UUID, program: SessionProgram = .terminal, size: TerminalSize, text: String? = nil) throws -> SessionID? {
        let request = nextRequest()
        try send(.startSession(StartSession(request: request, project: project, program: program, size: size, text: text)))
        return try done(request)?.session
    }

    // The first request for a note with this action.
    func noteRequest(_ action: NoteRequest.Action, seconds: Double = 10, from start: Int = 0) throws -> NoteRequest? {
        try wait(seconds: seconds, from: start) { message -> NoteRequest? in
            guard case .noteRequest(let request) = message, request.action == action else {
                return nil
            }
            return request
        }
    }

    var noteRequests: [NoteRequest] {
        received.compactMap { message in
            guard case .noteRequest(let request) = message else {
                return nil
            }
            return request
        }
    }

    func templates(seconds: Double = 10, from start: Int = 0, where match: (TemplateList) -> Bool = { _ in true }) throws -> TemplateList? {
        try wait(seconds: seconds, from: start) { message -> TemplateList? in
            guard case .templatesChanged(let templates) = message, match(templates) else {
                return nil
            }
            return templates
        }
    }
}

// A window of a session that goes through the daemon, as Portal shows a session.
extension KeeperConnection {
    // The text of the output until `text` arrives. Nil when it does not arrive in the given time.
    func waitForOutput(containing text: String, seconds: Double = 10) throws -> String? {
        let deadline = Date.now.addingTimeInterval(seconds)
        var output: [UInt8] = []
        while Date.now < deadline {
            let message: WireMessage
            do {
                message = try nextMessage(timeout: Int32(max(1, deadline.timeIntervalSinceNow * 1000)))
            } catch ConnectionError.noAnswer {
                return nil
            }
            guard case .output(let bytes) = message else {
                continue
            }
            output += bytes
            if String(decoding: output, as: UTF8.self).contains(text) {
                return String(decoding: output, as: UTF8.self)
            }
        }
        return nil
    }
}
