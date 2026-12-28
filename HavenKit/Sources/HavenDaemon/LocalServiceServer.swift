import Darwin
import Dispatch
import Foundation
import HavenCore
@preconcurrency import XPC

// The side of havend of `LocalServiceClient`. It works on a queue of its own. The loop of the daemon
// gets each new client through `clients`.
final class LocalServiceServer: @unchecked Sendable {
    struct Client: Sendable {
        let descriptor: Int32
        let program: LocalProgram
    }

    typealias ProgramOf = @Sendable (xpc_object_t) -> LocalProgram?
    typealias ReadSessions = @Sendable () throws -> Set<SessionID>
    private typealias Give = @Sendable (Int32?) -> Void

    // A program behind a door. It has some messages that wait for a connection. An answer to such a
    // message carries the connection, so only the program that havend checked can get it.
    private struct Offer {
        let owner: xpc_connection_t
        var waiting: [xpc_object_t] = []
        // True after a request that got no message in time. The next request then does not wait. A new
        // message of the program ends this.
        var isStuck = false
    }

    private struct Request {
        let number: Int
        let give: Give
    }

    let clients: Inbox<Client>
    private let paths: HavenPaths
    private let programOf: ProgramOf
    private let log: @Sendable (String) -> Void
    private let queue = DispatchQueue(label: "haven.localservice.server")
    private let listener: xpc_connection_t
    // Protects everything below. A wait for the keepers uses it too.
    private let condition = NSCondition()
    // The last offer of a door counts. A door gets the one before it back when the last one ends.
    private var offers: [LocalDoor: [Offer]] = [:]
    // Those that came while the program behind the door had no message that waits.
    private var requests: [LocalDoor: [Request]] = [:]
    private var lastRequest = 0
    // The sessions of before the update to 0.7.1. Only their keepers have a socket. Nil before the first
    // read of the list.
    private var olderSessions: Set<SessionID>?
    private let readOlderSessions: ReadSessions

    private static let mostWaiting = 16
    // The program behind a door waits again directly after each connection. So a longer time means that
    // it does not work.
    private static let longestRequest = DispatchTimeInterval.seconds(1)

    // The service of the launchd job of havend. macOS gives the name only to the program of that job.
    static func ofTheLaunchdJob(paths: HavenPaths, olderSessions: @escaping ReadSessions, log: @escaping @Sendable (String) -> Void) throws -> LocalServiceServer {
        let listener = xpc_connection_create_mach_service(HavenIdentifiers.daemon, nil, UInt64(XPC_CONNECTION_MACH_SERVICE_LISTENER))
        guard xpc_connection_set_peer_team_identity_requirement(listener, nil) == 0 else {
            throw DaemonError.noCheckOfTheClients
        }
        return try LocalServiceServer(listener: listener, paths: paths, olderSessions: olderSessions, programOf: LocalProgram.sender, log: log)
    }

    init(
        listener: xpc_connection_t,
        paths: HavenPaths,
        olderSessions: @escaping ReadSessions = { [] },
        programOf: @escaping ProgramOf,
        log: @escaping @Sendable (String) -> Void
    ) throws {
        self.listener = listener
        self.paths = paths
        readOlderSessions = olderSessions
        self.programOf = programOf
        self.log = log
        clients = try Inbox()
    }

    // `onFailure` runs when macOS does not give the name of the service to this program.
    func start(onFailure: @escaping @Sendable () -> Void = {}) {
        xpc_connection_set_target_queue(listener, queue)
        xpc_connection_set_event_handler(listener) { [weak self] event in
            guard xpc_get_type(event) == XPC_TYPE_CONNECTION else {
                onFailure()
                return
            }
            self?.accept(event as! xpc_connection_t)
        }
        xpc_connection_activate(listener)
    }

    func stop() {
        xpc_connection_cancel(listener)
        for client in clients.take() {
            Descriptor.close(client.descriptor)
        }
    }

    // MARK: - The keepers, for the loop of the daemon

    var offeredSessions: Set<SessionID> {
        condition.withLock { sessionsWithAnOffer }
    }

    // The errors are those of a socket: ECONNREFUSED when the keeper is gone and its file is still there,
    // EAGAIN when the keeper runs and did not offer its session yet, and ETIMEDOUT when it does not work.
    func openKeeper(of id: SessionID) throws -> Int32 {
        let done = DispatchSemaphore(value: 0)
        let result = Slot<Int32>()
        open(.session(id)) { connection in
            result.put(connection)
            done.signal()
        }
        done.wait()
        if let connection = result.value {
            return connection
        }
        return try openWithoutAnOffer(id)
    }

    // After a new start of havend, each keeper offers its session again. Without this wait, the first
    // look of the engine finds a session without its keeper.
    func waitForTheKeepers(atMost seconds: TimeInterval) {
        let files = (try? FileManager.default.contentsOfDirectory(at: paths.run, includingPropertiesForKeys: nil)) ?? []
        let expected = Set(files.compactMap { file -> SessionID? in
            guard let id = paths.sessionID(ofSocket: file) else {
                return nil
            }
            let mark = KeeperMark(at: file)
            guard case .process = mark, mark.canHaveAKeeper() else {
                return nil
            }
            return id
        })

        let end = Date(timeIntervalSinceNow: seconds)
        condition.lock()
        defer { condition.unlock() }
        while !expected.isSubset(of: sessionsWithAnOffer) {
            guard condition.wait(until: end) else {
                return
            }
        }
    }

    // Another program can remove or replace the file of a session. Without the file, the next start of
    // havend does not wait for that keeper.
    func restoreTheFiles() {
        let keepers = condition.withLock {
            sessionsWithAnOffer.compactMap { id in
                offers[.session(id)]?.last.map { (id, xpc_connection_get_pid($0.owner)) }
            }
        }
        for (id, process) in keepers {
            let file = paths.socket(for: id)
            guard process > 1, KeeperMark(at: file) != .process(process) else {
                continue
            }
            do {
                try KeeperMark.write(process, to: file)
            } catch {
                log("the file of the session \(id) is not written: \(error)")
            }
        }
    }

    private var sessionsWithAnOffer: Set<SessionID> {
        Set(offers.keys.compactMap { door in
            guard case .session(let id) = door else {
                return nil
            }
            return id
        })
    }

    private func openWithoutAnOffer(_ id: SessionID) throws -> Int32 {
        guard !offeredSessions.contains(id) else {
            throw SystemError("connect", code: ETIMEDOUT)
        }
        let socket = paths.socket(for: id)
        let mark = KeeperMark(at: socket)
        switch mark {
        case .none:
            throw SystemError("connect", code: ENOENT)
        case .socket:
            let connection = try UnixSocket.connect(to: socket)
            // Only a session of before the update has a socket. Another session stays in the list, because
            // its keeper can still run.
            guard isOlder(id) else {
                Descriptor.close(connection)
                throw SystemError("connect", code: EAGAIN)
            }
            return connection
        case .process, .unknown:
            throw SystemError("connect", code: mark.canHaveAKeeper() ? EAGAIN : ECONNREFUSED)
        }
    }

    private func isOlder(_ id: SessionID) -> Bool {
        readTheOlderSessions()
        return condition.withLock { olderSessions?.contains(id) == true }
    }

    // The keychain can be closed for a moment after a restart of the Mac. So a failed read gets a new try.
    // The first read must come before the first read of the keys: see `HavenKeyStore.olderSessions`. False
    // while the list is not there.
    @discardableResult
    func readTheOlderSessions() -> Bool {
        guard condition.withLock({ olderSessions == nil }) else {
            return true
        }
        guard let sessions = try? readOlderSessions() else {
            return false
        }
        condition.withLock {
            if olderSessions == nil {
                olderSessions = sessions.subtracting(sessionsWithAnOffer)
            }
        }
        return true
    }

    // The loop of the daemon tells which sessions still run. The id of an ended one does not count again.
    func keepOlderSessions(of running: Set<SessionID>) {
        condition.withLock { olderSessions?.formIntersection(running) }
    }

    // MARK: - The doors of other programs

    // Gives one end of a new connection to this door. The program behind the door gets the other end.
    // Nil when no program is behind the door, or when it does not work.
    private func open(_ door: LocalDoor, give: @escaping Give) {
        condition.lock()
        guard let last = offers[door]?.indices.last else {
            condition.unlock()
            give(nil)
            return
        }
        guard offers[door]?[last].waiting.isEmpty == false, let message = offers[door]?[last].waiting.removeFirst() else {
            guard offers[door]?[last].isStuck == false else {
                condition.unlock()
                give(nil)
                return
            }
            lastRequest += 1
            let number = lastRequest
            requests[door, default: []].append(Request(number: number, give: give))
            condition.unlock()
            queue.asyncAfter(deadline: .now() + Self.longestRequest) { [weak self] in
                self?.giveUp(number, at: door)
            }
            return
        }
        condition.unlock()
        give(answer(message))
    }

    private func answer(_ message: xpc_object_t) -> Int32? {
        guard let reply = xpc_dictionary_create_reply(message),
              let program = xpc_dictionary_get_remote_connection(message),
              let (own, other) = try? UnixSocket.pair() else {
            return nil
        }
        LocalMessage.putSocket(other, in: reply)
        Descriptor.close(other)
        xpc_connection_send_message(program, reply)
        return own
    }

    private func giveUp(_ number: Int, at door: LocalDoor) {
        let request: Request? = condition.withLock {
            guard let index = requests[door]?.firstIndex(where: { $0.number == number }) else {
                return nil
            }
            if let last = offers[door]?.indices.last {
                offers[door]?[last].isStuck = true
            }
            return requests[door]?.remove(at: index)
        }
        request?.give(nil)
    }

    // The first keeper of a session keeps it. A second Portal takes the place of the first one until it
    // ends, as with a socket.
    private func take(_ door: LocalDoor, of client: xpc_connection_t) -> Bool {
        condition.withLock {
            if case .session(let id) = door {
                if let current = offers[door]?.last, current.owner !== client {
                    return false
                }
                olderSessions?.remove(id)
            }
            // A program can offer its door two times, for example after a slow start of havend. Its messages
            // that wait stay.
            guard offers[door]?.contains(where: { $0.owner === client }) != true else {
                return true
            }
            offers[door, default: []].append(Offer(owner: client))
            condition.broadcast()
            return true
        }
    }

    // False when this program is not behind the door.
    private func keep(_ message: xpc_object_t, for door: LocalDoor, of client: xpc_connection_t) -> Bool {
        condition.lock()
        guard let index = offers[door]?.firstIndex(where: { $0.owner === client }), let count = offers[door]?[index].waiting.count, count < Self.mostWaiting else {
            condition.unlock()
            return false
        }
        offers[door]?[index].isStuck = false
        // Only the last one gets the requests.
        guard index == offers[door]?.indices.last, let request = requests[door]?.first else {
            offers[door]?[index].waiting.append(message)
            condition.unlock()
            return true
        }
        requests[door]?.removeFirst()
        condition.unlock()
        request.give(answer(message))
        return true
    }

    private func forget(_ client: xpc_connection_t, at door: LocalDoor? = nil) {
        condition.withLock {
            for name in door.map({ [$0] }) ?? Array(offers.keys) {
                offers[name]?.removeAll { $0.owner === client }
                if offers[name]?.isEmpty == true {
                    offers[name] = nil
                }
            }
        }
    }

    // MARK: - The clients

    private func accept(_ client: xpc_connection_t) {
        xpc_connection_set_target_queue(client, queue)
        xpc_connection_set_event_handler(client) { [weak self] event in
            self?.handle(event, from: client)
        }
        xpc_connection_activate(client)
    }

    private func handle(_ event: xpc_object_t, from client: xpc_connection_t) {
        guard xpc_get_type(event) == XPC_TYPE_DICTIONARY else {
            forget(client)
            return
        }
        guard let (kind, door) = LocalMessage.read(event), let program = programOf(event) else {
            log("refused a program that is not of Haven or Portal")
            refuse(event, of: client)
            return
        }
        switch kind {
        case .open:
            guard program.canOpen(door) else {
                refuse(event, of: client)
                return
            }
            connect(program, to: door) { [weak self] connection in
                self?.give(connection, to: client, for: event)
            }
        case .offer:
            guard let reply = xpc_dictionary_create_reply(event) else {
                return
            }
            LocalMessage.setTaken(program.canOffer(door) && take(door, of: client), in: reply)
            xpc_connection_send_message(client, reply)
        case .next:
            if !program.canOffer(door) || !keep(event, for: door, of: client) {
                refuse(event, of: client)
            }
        case .withdraw:
            forget(client, at: door)
        }
    }

    private func refuse(_ message: xpc_object_t, of client: xpc_connection_t) {
        give(nil, to: client, for: message)
    }

    private func give(_ connection: Int32?, to client: xpc_connection_t, for message: xpc_object_t) {
        defer { connection.map(Descriptor.close) }
        guard let reply = xpc_dictionary_create_reply(message) else {
            return
        }
        if let connection {
            LocalMessage.putSocket(connection, in: reply)
        }
        xpc_connection_send_message(client, reply)
    }

    private func connect(_ program: LocalProgram, to door: LocalDoor, give: @escaping Give) {
        switch door {
        case .daemon:
            guard let (own, other) = try? UnixSocket.pair() else {
                give(nil)
                return
            }
            clients.put(Client(descriptor: own, program: program))
            give(other)
        case .portal:
            open(door, give: give)
        case .session(let id):
            open(door) { [weak self] connection in
                give(connection ?? (try? self?.openWithoutAnOffer(id)))
            }
        }
    }
}

private extension LocalProgram {
    // Portal opens a session through the daemon, which knows if the user blocks Portal on this Mac.
    func canOpen(_ door: LocalDoor) -> Bool {
        switch door {
        case .daemon: self != .keeper
        case .portal, .session: self == .tool
        }
    }

    func canOffer(_ door: LocalDoor) -> Bool {
        switch door {
        case .daemon: false
        case .portal: self == .portal
        case .session: self == .keeper
        }
    }
}
