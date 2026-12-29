import Darwin
import Foundation
import HavenCore
import HavenLink
import HavenWire

// The sample Haven of the demo of Portal. It is an object in the app itself: no Mac, no network and
// no program. It answers the same messages as a real Haven, through a pair of sockets inside this
// process. So each screen of Portal works in the demo as it does with a real Haven.
//
// Everything stays in memory and is gone with the object. The state is on one queue.
public final class DemoHaven: @unchecked Sendable {
    public static let name = "Demo Mac"

    public let info = HavenInfo(id: UUID(), name: DemoHaven.name)

    // One connection of Portal: the control connection, or the terminal of one session.
    private final class Client {
        let descriptor: Int32
        var source: DispatchSourceRead?
        var link = LinkDecoder()
        var followsTheState = false
        // Only for a terminal.
        var session: SessionID?
        var terminal = WireDecoder()
        var size: TerminalSize?

        init(descriptor: Int32) {
            self.descriptor = descriptor
        }
    }

    private let queue = DispatchQueue(label: "haven.demo")
    private let workTime: DispatchTimeInterval
    private var state: DemoState
    private var sessions: [SessionID: DemoSession] = [:]
    private var clients: [Int32: Client] = [:]
    private var isClosed = false

    // `workTime` is the time that a session works before it answers.
    public init(workTime: DispatchTimeInterval = .milliseconds(900)) {
        self.workTime = workTime
        state = DemoState(haven: info)
    }

    // The end of the demo. Each connection closes.
    public func close() {
        queue.async { [self] in
            isClosed = true
            clients.values.forEach(drop)
        }
    }

    // MARK: - The connections

    // One end of a new pair of sockets. The demo reads and writes the other end.
    func connect() throws -> Int32 {
        let (portal, own) = try UnixSocket.pair()
        do {
            try Descriptor.setNonBlocking(own)
        } catch {
            Descriptor.close(portal)
            Descriptor.close(own)
            throw error
        }
        queue.async { [self] in
            add(Client(descriptor: own))
        }
        return portal
    }

    private func add(_ client: Client) {
        guard !isClosed else {
            Descriptor.close(client.descriptor)
            return
        }
        clients[client.descriptor] = client
        let source = DispatchSource.makeReadSource(fileDescriptor: client.descriptor, queue: queue)
        source.setEventHandler { [weak self, weak client] in
            if let self, let client {
                read(client)
            }
        }
        source.setCancelHandler { [descriptor = client.descriptor] in
            Descriptor.close(descriptor)
        }
        client.source = source
        source.resume()
    }

    private func drop(_ client: Client) {
        guard clients.removeValue(forKey: client.descriptor) != nil else {
            return
        }
        client.source?.cancel()
        client.source = nil
    }

    private func read(_ client: Client) {
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        switch Descriptor.read(client.descriptor, into: &buffer) {
        case .bytes(let count):
            do {
                try take(Array(buffer[..<count]), from: client)
            } catch {
                drop(client)
            }
        case .wouldBlock:
            break
        case .closed, .failed:
            drop(client)
        }
    }

    private func take(_ bytes: [UInt8], from client: Client) throws {
        guard client.session == nil else {
            client.terminal.append(bytes)
            try takeTheMessagesOfTheTerminal(client)
            return
        }
        client.link.append(bytes)
        while client.session == nil, let message = try client.link.next() {
            try take(message, from: client)
        }
    }

    private func send(_ messages: [LinkMessage], to client: Client) {
        write(messages.flatMap(LinkFrame.encode), to: client)
    }

    private func send(_ message: WireMessage, to client: Client) {
        write(WireFrame.encode(message), to: client)
    }

    private func write(_ bytes: [UInt8], to client: Client) {
        do {
            try Descriptor.writeAll(client.descriptor, bytes)
        } catch {
            drop(client)
        }
    }

    // MARK: - The control connection

    private func take(_ message: LinkMessage, from client: Client) throws {
        switch message {
        case .hello:
            send([.welcome(state.welcome)], to: client)
        case .watch:
            client.followsTheState = true
            send([.state(state.all)], to: client)
        case .openSession(let request):
            try open(request.session, for: client)
        default:
            guard let answer = state.answer(message) else {
                return
            }
            if let started = answer.started {
                sessions[started.session.id] = DemoSession(of: started.session, startText: started.text, continuesAnEarlierSession: started.continuesAnEarlierSession)
            }
            tell(answer.changes)
            send([answer.reply], to: client)
            answer.ended.forEach(end)
            if let started = answer.started, started.text != nil {
                tell([state.setActivity(.done, of: started.session.id)].compactMap { $0 })
            }
        }
    }

    private func tell(_ changes: [LinkMessage]) {
        for client in clients.values where client.followsTheState {
            send(changes, to: client)
        }
    }

    private func end(_ session: SessionID) {
        sessions[session] = nil
        for client in terminals(of: session) {
            send(.programExit(ProgramExit(code: 0, signal: nil, requested: true)), to: client)
            drop(client)
        }
    }

    // MARK: - The terminals

    private func terminals(of session: SessionID) -> [Client] {
        clients.values.filter { $0.session == session }
    }

    private func open(_ id: SessionID, for client: Client) throws {
        guard let session = state.session(id), !session.isEnded else {
            send([.refused(LinkRefusal(reason: "This session no longer exists."))], to: client)
            drop(client)
            return
        }
        if sessions[id] == nil {
            sessions[id] = DemoSession(of: session)
        }
        client.session = id
        send([.sessionOpened], to: client)
        client.terminal.append(client.link.takeRest())
        try takeTheMessagesOfTheTerminal(client)
    }

    private func takeTheMessagesOfTheTerminal(_ client: Client) throws {
        while clients[client.descriptor] === client, let message = try client.terminal.next() {
            take(message, from: client)
        }
    }

    private func take(_ message: WireMessage, from client: Client) {
        guard let id = client.session else {
            return
        }
        switch message {
        case .hello(let hello):
            greet(client, hello, session: id)
        case .input(let bytes):
            type(bytes, in: id)
        case .resize(let size):
            client.size = size
            draw(id, for: client)
        case .clearScreen:
            sessions[id]?.clear()
            drawEachTerminal(of: id)
        case .detach:
            drop(client)
        default:
            break
        }
    }

    private func greet(_ client: Client, _ hello: Hello, session id: SessionID) {
        let size = hello.size ?? .fallback
        client.size = size
        let session = state.session(id)
        let info = SessionInfo(
            id: id,
            name: session?.name,
            command: [],
            workingDirectory: session?.folder ?? DemoState.home,
            keeperProcess: 0,
            programProcess: 0,
            startedAt: session?.startedAt ?? .now,
            size: size,
            terminalClients: 1,
            title: nil
        )
        send(.welcome(Welcome(session: info, clearsTheScreen: true)), to: client)
        draw(id, for: client)
    }

    private func draw(_ id: SessionID, for client: Client) {
        guard let session = sessions[id], let size = client.size, size.isUsable else {
            return
        }
        send(.output(session.screen(columns: Int(size.columns), rows: Int(size.rows))), to: client)
    }

    private func drawEachTerminal(of id: SessionID) {
        terminals(of: id).forEach { draw(id, for: $0) }
    }

    private func type(_ bytes: [UInt8], in id: SessionID) {
        let outcome = sessions[id]?.type(bytes)
        drawEachTerminal(of: id)
        guard outcome == .works else {
            return
        }
        tell([state.setActivity(.working, of: id)].compactMap { $0 })
        queue.asyncAfter(deadline: .now() + workTime) { [weak self] in
            self?.finishTheWork(of: id)
        }
    }

    private func finishTheWork(of id: SessionID) {
        guard sessions[id] != nil else {
            return
        }
        sessions[id]?.finish()
        drawEachTerminal(of: id)
        tell([state.setActivity(.done, of: id)].compactMap { $0 })
    }
}
