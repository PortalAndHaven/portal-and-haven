import Darwin
import Foundation
import HavenCore
import HavenLink
import HavenWire

// The part of the daemon that serves the clients on its socket: Portal, the Haven app and the
// haven tool. It works on the thread of the loop of the daemon, as the engine does.
final class LinkServer {
    private enum Limits {
        static let clients = 64
        static let readBufferSize = 64 * 1024
        static let readsPerTurn = 16
        // A client that does not read its changes gets no more. When it connects again, it gets the
        // whole state.
        static let outboxBytes = 8 * 1024 * 1024
        // On a session connection, the daemon stops to read from one side while the other side has
        // this much to take. So the slow side slows down the fast side. The memory of the daemon
        // then does not grow.
        static let relayBytes = 1024 * 1024
    }

    private enum Polled {
        case listener
        case client(LinkClient)
        case keeper(LinkClient, Endpoint)
    }

    private let engine: HavenEngine
    private let paths: HavenPaths
    private let check: ClientCheck
    private let appearance: GhosttyAppearance
    private let log: (String) -> Void
    // The loop of the daemon sets this. It runs after a client changed the settings.
    var onSettingsChange: () -> Void = {}
    private var listener: Int32
    // The file of the socket of this daemon. A different daemon can put its own socket at the same path.
    private var socketFile: ino_t?
    private var clients: [LinkClient] = []
    private var limiter = ChangeLimiter()
    // True while the engine does the work of a request. A change from a request does not wait. A
    // client must get it before the answer.
    private var isAnswering = false
    private var polled: [Polled] = []
    private var buffer = [UInt8](repeating: 0, count: Limits.readBufferSize)

    init(engine: HavenEngine, paths: HavenPaths, check: ClientCheck, appearance: GhosttyAppearance, log: @escaping (String) -> Void) throws {
        self.engine = engine
        self.paths = paths
        self.check = check
        self.appearance = appearance
        self.log = log
        // After a restart of the daemon, Portal connects each window again at the same moment.
        // macOS refuses a connection when more connections wait than the backlog permits.
        listener = try UnixSocket.listen(at: paths.daemonSocket, backlog: Int32(Limits.clients))
        socketFile = Self.fileNumber(of: paths.daemonSocket)

        engine.onChange = { [unowned self] change in
            report(change, now: .now)
        }
    }

    // At the stop of the daemon. A client then finds no socket. So it knows that the daemon does not run.
    func stop() {
        guard listener >= 0 else {
            return
        }
        Descriptor.close(listener)
        listener = -1
        if let socketFile, Self.fileNumber(of: paths.daemonSocket) == socketFile {
            unlink(paths.daemonSocket.path(percentEncoded: false))
        }

        for client in clients {
            client.endpoint.close()
            client.keeper?.close()
        }
        clients.removeAll()
    }

    private static func fileNumber(of url: URL) -> ino_t? {
        var info = stat()
        guard lstat(url.path(percentEncoded: false), &info) == 0 else {
            return nil
        }
        return info.st_ino
    }

    // MARK: - The loop

    // The entries for poll. The loop gives the same entries back to `handle` after poll.
    func pollEntries() -> [pollfd] {
        polled = [.listener]
        var entries = [pollfd(fd: listener, events: Int16(POLLIN), revents: 0)]

        for client in clients {
            if !client.endpoint.isClosed {
                polled.append(.client(client))
                entries.append(entry(for: client.endpoint, mayRead: mayRead(from: client)))
            }
            if let keeper = client.keeper, !keeper.isClosed {
                polled.append(.keeper(client, keeper))
                entries.append(entry(for: keeper, mayRead: client.endpoint.outbox.byteCount < Limits.relayBytes))
            }
        }
        return entries
    }

    func handle(_ entries: ArraySlice<pollfd>, now: ContinuousClock.Instant) {
        for (item, entry) in zip(polled, entries) where entry.revents != 0 {
            let readable = entry.revents & Int16(POLLIN | POLLHUP | POLLERR) != 0
            let writable = entry.revents & Int16(POLLOUT) != 0

            // An end can close after poll, in this turn. A new connection can then have the same
            // descriptor number. So an end that is closed is never used again.
            switch item {
            case .listener:
                acceptClients(now: now)
            case .client(let client) where client.endpoint.isClosed:
                continue
            case .keeper(_, let keeper) where keeper.isClosed:
                continue
            case .client(let client):
                if writable {
                    client.endpoint.flush()
                }
                if readable {
                    read(from: client, now: now)
                }
            case .keeper(let client, let keeper):
                if writable {
                    keeper.flush()
                }
                if readable {
                    read(from: keeper, for: client, now: now)
                }
            }
        }

        for id in limiter.due(now: now) {
            reportSession(id)
        }
        finishTurn(now: now)
    }

    // The next moment when the loop must call `handle`, also when no socket is ready.
    var nextDeadline: ContinuousClock.Instant? {
        let closing = clients.flatMap { [$0.endpoint.closingDeadline, $0.keeper?.closingDeadline] }
        return ([limiter.nextDeadline] + closing).compactMap { $0 }.min()
    }

    // A socket with nothing to read or to write now is left out of poll. A side that may not read
    // now could otherwise wake poll again and again when its other end closed.
    private func entry(for endpoint: Endpoint, mayRead: Bool) -> pollfd {
        var events: Int16 = 0
        if mayRead || endpoint.isClosing {
            events |= Int16(POLLIN)
        }
        if !endpoint.outbox.isEmpty {
            events |= Int16(POLLOUT)
        }
        return pollfd(fd: events == 0 ? -1 : endpoint.descriptor, events: events, revents: 0)
    }

    private func mayRead(from client: LinkClient) -> Bool {
        guard let keeper = client.keeper else {
            // A client that sends requests and does not read the answers must wait.
            return client.endpoint.outbox.byteCount < Limits.outboxBytes
        }
        return keeper.outbox.byteCount < Limits.relayBytes
    }

    private func finishTurn(now: ContinuousClock.Instant) {
        for client in clients {
            for endpoint in [client.endpoint, client.keeper].compactMap({ $0 }) {
                endpoint.flush()
                endpoint.continueClosing(now: now)
            }
        }
        clients.removeAll(where: \.isGone)
    }

    // MARK: - Clients

    private func acceptClients(now: ContinuousClock.Instant) {
        while true {
            let descriptor: Int32?
            do {
                descriptor = try UnixSocket.accept(listener)
            } catch {
                log("accept failed: \(error)")
                return
            }
            guard let descriptor else {
                return
            }

            let client = LinkClient(descriptor: descriptor)
            clients.append(client)
            if clients.count > Limits.clients {
                refuse(client, "Haven has too many connections at the moment.", now: now)
                continue
            }
            if let reason = check.refusal(for: descriptor) {
                log("refused a client: \(reason)")
                refuse(client, reason, now: now)
            }
        }
    }

    private func read(from client: LinkClient, now: ContinuousClock.Instant) {
        let endpoint = client.endpoint
        guard !endpoint.isClosed else {
            return
        }
        guard !endpoint.isClosing else {
            endpoint.drain(using: &buffer)
            return
        }

        for _ in 0..<Limits.readsPerTurn {
            switch Descriptor.read(endpoint.descriptor, into: &buffer) {
            case .bytes(let count):
                if let keeper = client.keeper {
                    keeper.send(Array(buffer[..<count]))
                    guard keeper.outbox.byteCount < Limits.relayBytes else {
                        return
                    }
                    continue
                }
                buffer.withUnsafeBytes { client.decoder.append(UnsafeRawBufferPointer(rebasing: $0[..<count])) }
                readMessages(of: client, now: now)
                guard endpoint.isOpen else {
                    return
                }
            case .wouldBlock:
                return
            case .closed, .failed:
                endpoint.close()
                client.keeper?.finish(now: now)
                return
            }
        }
    }

    private func read(from keeper: Endpoint, for client: LinkClient, now: ContinuousClock.Instant) {
        guard !keeper.isClosed else {
            return
        }
        guard !keeper.isClosing else {
            keeper.drain(using: &buffer)
            return
        }

        for _ in 0..<Limits.readsPerTurn {
            switch Descriptor.read(keeper.descriptor, into: &buffer) {
            case .bytes(let count):
                client.endpoint.send(Array(buffer[..<count]))
                guard client.endpoint.outbox.byteCount < Limits.relayBytes else {
                    return
                }
            case .wouldBlock:
                return
            case .closed, .failed:
                keeper.close()
                client.endpoint.finish(now: now)
                return
            }
        }
    }

    private func readMessages(of client: LinkClient, now: ContinuousClock.Instant) {
        do {
            // After `open session`, the rest of the bytes belongs to the keeper.
            while client.endpoint.isOpen, client.keeper == nil, let message = try client.decoder.next() {
                handle(message, from: client, now: now)
            }
        } catch {
            log("\(client.name) sent a message that is not valid: \(error)")
            client.endpoint.close()
        }
    }

    private func refuse(_ client: LinkClient, _ reason: String, now: ContinuousClock.Instant) {
        client.send(.refused(LinkRefusal(reason: reason)))
        client.endpoint.finish(now: now)
    }

    // MARK: - Messages

    private func handle(_ message: LinkMessage, from client: LinkClient, now: ContinuousClock.Instant) {
        switch (client.stage, message) {
        case (.greeting, .hello(let hello)):
            greet(client, hello, now: now)
        case (.greeting, .openSession(let request)):
            open(request, for: client, now: now)
        case (.control, .watch):
            client.isWatching = true
            client.send(.state(state()))
        case (.control, .addProject(let request)):
            answer(client, request.request) {
                LinkDone(request: request.request, project: try engine.addProject(name: request.name, folder: request.folder).id)
            }
        case (.control, .renameProject(let request)):
            answer(client, request.request) {
                try engine.renameProject(request.project, to: request.name)
                return LinkDone(request: request.request)
            }
        case (.control, .removeProject(let request)):
            answer(client, request.request) {
                try engine.removeProject(request.project)
                return LinkDone(request: request.request)
            }
        case (.control, .startSession(let request)):
            answer(client, request.request) {
                LinkDone(request: request.request, session: try engine.startSession(project: request.project, program: request.program, size: request.size))
            }
        case (.control, .endSession(let request)):
            answer(client, request.request) {
                try engine.endSession(request.session)
                return LinkDone(request: request.request)
            }
        case (.control, .renameSession(let request)):
            answer(client, request.request) {
                try engine.renameSession(request.session, to: request.name)
                return LinkDone(request: request.request)
            }
        case (.control, .allowNameChange(let request)):
            answer(client, request.request) {
                try engine.letTheProgramChangeTheName(of: request.session, request.allowed)
                return LinkDone(request: request.request)
            }
        case (.control, .memoryRequest(let request)):
            client.send(.memory(LinkMemory(request: request.request, sessions: memory())))
        case (.control, .appearanceRequest(let request)):
            client.send(.appearance(LinkAppearance(request: request.request, lines: appearance.lines())))
        case (.control, .folderRequest(let request)):
            client.send(folders(request))
        case (.control, .closeSession(let request)):
            answer(client, request.request) {
                try engine.closeSession(request.session)
                return LinkDone(request: request.request)
            }
        case (.control, .programCheck(let request)):
            do {
                client.send(.programChecked(LinkProgramCheck(request: request.request, programRuns: try engine.programRuns(in: request.session))))
            } catch {
                client.send(.failed(LinkFailure(request: request.request, reason: "\(error)")))
            }
        case (.control, .renameHaven(let request)):
            answer(client, request.request) {
                try engine.renameHaven(to: request.name)
                return LinkDone(request: request.request)
            }
        case (.control, .settingsRequest(let request)):
            client.send(.settings(LinkSettings(request: request.request, settings: engine.state.settings)))
        case (.control, .changeSettings(let request)):
            answer(client, request.request) {
                try engine.changeSettings(to: request.settings)
                onSettingsChange()
                return LinkDone(request: request.request)
            }
        case (.control, .accessRequest(let request)):
            client.send(.access(LinkAccess(request: request.request, canOpenAllFiles: FileAccess.canOpenAllFiles())))
        default:
            // The client does not follow the order of the messages. Nothing that it sends next can
            // be trusted. So the connection ends.
            log("\(client.name) sent a message that does not fit. Its connection ends.")
            client.endpoint.close()
        }
    }

    private func greet(_ client: LinkClient, _ hello: LinkHello, now: ContinuousClock.Instant) {
        guard hello.version == LinkProtocol.version else {
            refuse(client, Self.otherVersion(hello.version), now: now)
            return
        }
        client.name = "\(hello.client.rawValue) \"\(hello.name)\""
        client.stage = .control
        client.send(.welcome(LinkWelcome(haven: engine.state.haven)))
    }

    private func open(_ request: OpenSession, for client: LinkClient, now: ContinuousClock.Instant) {
        guard request.version == LinkProtocol.version else {
            refuse(client, Self.otherVersion(request.version), now: now)
            return
        }
        guard engine.state.sessions.contains(where: { $0.id == request.session }) else {
            refuse(client, StateError.sessionNotFound.description, now: now)
            return
        }
        guard let descriptor = try? UnixSocket.connect(to: paths.socket(for: request.session)) else {
            refuse(client, EngineError.noConnection.description, now: now)
            return
        }
        let keeper = Endpoint(descriptor: descriptor)
        guard (try? Descriptor.setNonBlocking(descriptor)) != nil else {
            refuse(client, EngineError.noConnection.description, now: now)
            return
        }

        client.name = "a window of the session \(request.session)"
        client.stage = .relay(keeper)
        client.send(.sessionOpened)
        keeper.send(client.decoder.takeRest())
    }

    private func answer(_ client: LinkClient, _ request: Int, _ work: () throws -> LinkDone) {
        isAnswering = true
        defer { isAnswering = false }

        do {
            client.send(.done(try work()))
        } catch {
            client.send(.failed(LinkFailure(request: request, reason: "\(error)")))
        }
    }

    private static func otherVersion(_ version: UInt16) -> String {
        "This Haven uses version \(LinkProtocol.version) of the messages and the client uses version \(version)."
    }

    // MARK: - What the clients get

    // The sessions that run and the ended sessions that Haven keeps.
    private func state() -> LinkState {
        let running = engine.sessions().map(SessionSummary.init)
        let ended = engine.endedSessions().map { SessionSummary($0, live: nil) }
        return LinkState(projects: engine.state.projects, sessions: running + ended)
    }

    // The folders that a client can choose for a new project. A hidden folder and an app are left
    // out. The list never looks inside a folder of the list. macOS asks the user for permission
    // when a program looks inside a folder such as Documents.
    private func folders(_ request: FolderRequest) -> LinkMessage {
        let home = engine.state.homeFolderProject.folder
        let path = HavenState.clean(request.path ?? home)
        guard HavenState.isFolder(path) else {
            return .failed(LinkFailure(request: request.request, reason: StateError.folderNotFound(path).description))
        }
        guard let items = try? FileManager.default.contentsOfDirectory(at: URL(filePath: path, directoryHint: .isDirectory), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return .failed(LinkFailure(request: request.request, reason: StateError.folderNotReadable(path).description))
        }

        let names = items
            .filter { $0.pathExtension != "app" && HavenState.isFolder($0.path(percentEncoded: false)) }
            .map(\.lastPathComponent)
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return .folders(LinkFolders(request: request.request, path: path, home: home, folders: names))
    }

    private func memory() -> [SessionMemory] {
        let table = ProcessTable.current()
        return engine.sessions().compactMap { session in
            engine.memory(of: session.stored.id, in: table).map { SessionMemory(session: session.stored.id, bytes: $0) }
        }
    }

    // The engine calls this after each change. A change of a session can wait. So a title that
    // changes many times in a second does not reach the clients each time.
    private func report(_ change: HavenChange, now: ContinuousClock.Instant) {
        switch change {
        case .havenChanged:
            broadcast(.havenChanged(engine.state.haven))
        case .projectChanged(let id):
            guard let project = engine.state.projects.first(where: { $0.id == id }) else {
                return
            }
            broadcast(.projectChanged(project))
        case .projectRemoved(let id):
            broadcast(.removed(LinkRemoval(projects: [id])))
        case .sessionChanged(let id) where isAnswering:
            limiter.reportNow(id, now: now)
            reportSession(id)
        case .sessionChanged(let id):
            if limiter.mayReport(id, now: now) {
                reportSession(id)
            }
        case .sessionEnded(let session):
            limiter.forget(session.id)
            broadcast(.sessionChanged(SessionSummary(session, live: nil)))
        case .sessionsRemoved(let ids):
            for id in ids {
                limiter.forget(id)
            }
            broadcast(.removed(LinkRemoval(sessions: ids)))
        }
    }

    private func reportSession(_ id: SessionID) {
        guard let session = engine.session(id) else {
            return
        }
        broadcast(.sessionChanged(SessionSummary(session)))
    }

    private func broadcast(_ message: LinkMessage) {
        let frame = LinkFrame.encode(message)
        for client in clients where client.isWatching && client.endpoint.isOpen {
            client.endpoint.send(frame)
            if client.endpoint.outbox.byteCount > Limits.outboxBytes {
                log("\(client.name) does not read its changes. Its connection ends.")
                client.endpoint.close()
            }
        }
    }
}

extension SessionSummary {
    init(_ session: EngineSession) {
        self.init(session.stored, live: session.live)
    }

    init(_ stored: StoredSession, live: SessionInfo?) {
        self.init(
            id: stored.id,
            project: stored.project,
            program: stored.program,
            command: stored.command,
            folder: stored.folder,
            name: stored.name,
            earlierNames: stored.earlierNames,
            programCanChangeTheName: stored.programCanChangeTheName,
            startedAt: stored.startedAt,
            endedAt: stored.endedAt,
            exitCode: stored.exit?.code,
            exitSignal: stored.exit?.signal,
            endedOnRequest: stored.exit?.requested,
            closedAt: stored.closedAt,
            windows: live?.terminalClients
        )
    }
}
