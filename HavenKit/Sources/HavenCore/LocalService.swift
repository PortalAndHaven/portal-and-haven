#if os(macOS)
import CHavenSystem
import Darwin
import Dispatch
import Foundation
import Synchronization
@preconcurrency import XPC

// The programs of Haven and Portal on one Mac reach each other through havend. A program asks havend
// for a connection over XPC, and havend gives one end of a pair of connected sockets back. macOS checks
// the signature of the two sides for each XPC message. No other program can get at the two ends, so the
// messages on that connection need no check of their own.
//
// havend sends an end only in the answer to a message that it checked. Only the program that sent the
// message can get its answer.
//
// A debug build without a team has no signature to check. Such a build uses the sockets in the home
// folder of Haven. So does a debug build with a home folder of its own, such as a test. A release build
// never does.

// A program of Haven or Portal, by its signature.
package enum LocalProgram: CaseIterable, Sendable {
    case havenApp
    case portal
    case tool
    case keeper

    package var identifier: String {
        switch self {
        case .havenApp: HavenIdentifiers.haven
        case .portal: HavenIdentifiers.portal
        case .tool: HavenIdentifiers.tool
        case .keeper: HavenIdentifiers.keeper
        }
    }

    package static func sender(of message: xpc_object_t) -> LocalProgram? {
        allCases.first { haven_message_is_from(message, $0.identifier) }
    }
}

// What a program can ask a connection to.
package enum LocalDoor: Hashable, Sendable {
    case daemon
    case portal
    case session(SessionID)

    private static let sessionMark = "session "

    package var name: String {
        switch self {
        case .daemon: "daemon"
        case .portal: "portal"
        case .session(let id): Self.sessionMark + id.rawValue
        }
    }

    package init?(name: String) {
        if name == LocalDoor.daemon.name {
            self = .daemon
            return
        }
        if name == LocalDoor.portal.name {
            self = .portal
            return
        }
        guard name.hasPrefix(Self.sessionMark), let id = SessionID(String(name.dropFirst(Self.sessionMark.count))) else {
            return nil
        }
        self = .session(id)
    }

    package init?(socket: URL, of paths: HavenPaths) {
        if socket == paths.daemonSocket {
            self = .daemon
            return
        }
        if socket == paths.portalSocket {
            self = .portal
            return
        }
        guard let id = paths.sessionID(ofSocket: socket), socket == paths.socket(for: id) else {
            return nil
        }
        self = .session(id)
    }
}

// The XPC messages. Each one goes to havend.
package enum LocalMessage {
    package enum Kind: String {
        // Asks for a connection to a door. The answer has it.
        case open
        // Says that this program is behind a door. The answer tells if havend agrees.
        case offer
        // Waits for the next connection to a door of this program. The answer comes when it is there.
        case next
        // Says that this program is not behind the door anymore. It gets no answer.
        case withdraw
    }

    private static let kindKey = "kind"
    private static let doorKey = "door"
    private static let socketKey = "socket"
    private static let takenKey = "taken"

    package static func make(_ kind: Kind, _ door: LocalDoor) -> xpc_object_t {
        let message = xpc_dictionary_create(nil, nil, 0)
        xpc_dictionary_set_string(message, kindKey, kind.rawValue)
        xpc_dictionary_set_string(message, doorKey, door.name)
        return message
    }

    package static func read(_ message: xpc_object_t) -> (kind: Kind, door: LocalDoor)? {
        guard xpc_get_type(message) == XPC_TYPE_DICTIONARY,
              let kind = xpc_dictionary_get_string(message, kindKey).flatMap({ Kind(rawValue: String(cString: $0)) }),
              let door = xpc_dictionary_get_string(message, doorKey).flatMap({ LocalDoor(name: String(cString: $0)) }) else {
            return nil
        }
        return (kind, door)
    }

    package static func putSocket(_ socket: Int32, in message: xpc_object_t) {
        xpc_dictionary_set_fd(message, socketKey, socket)
    }

    // macOS gives a new descriptor without "close on exec". A program that starts at that moment must
    // not get it.
    package static func takeSocket(from message: xpc_object_t) -> Int32? {
        guard xpc_get_type(message) == XPC_TYPE_DICTIONARY else {
            return nil
        }
        return ProcessStarts.withLock {
            let socket = xpc_dictionary_dup_fd(message, socketKey)
            guard socket >= 0 else {
                return nil
            }
            try? Descriptor.setCloseOnExec(socket)
            return socket
        }
    }

    package static func setTaken(_ isTaken: Bool, in message: xpc_object_t) {
        xpc_dictionary_set_bool(message, takenKey, isTaken)
    }

    package static func isTaken(_ message: xpc_object_t) -> Bool {
        xpc_get_type(message) == XPC_TYPE_DICTIONARY && xpc_dictionary_get_bool(message, takenKey)
    }
}

// The side of each program except havend.
package final class LocalServiceClient: @unchecked Sendable {
    package typealias Connect = @Sendable (DispatchQueue) -> xpc_connection_t

    private static let ofThisProgram = LocalServiceClient { queue in
        let connection = xpc_connection_create_mach_service(HavenIdentifiers.daemon, queue, 0)
        // Without the check, any program could answer. A cancelled connection gives only errors.
        if xpc_connection_set_peer_team_identity_requirement(connection, HavenIdentifiers.daemon) != 0 {
            xpc_connection_cancel(connection)
        }
        return connection
    }

    // Nil for a Haven that uses the sockets in its home folder. Only a debug build has one.
    package static func forHaven(at paths: HavenPaths) -> LocalServiceClient? {
        #if DEBUG
        guard paths == HavenPaths.standard(environment: [:]), hasATeam else {
            return nil
        }
        #endif
        return ofThisProgram
    }

    private static let hasATeam = CodeTeam.ofThisProgram() != nil

    private static let answerTime = DispatchTimeInterval.seconds(5)
    private static let mostTries = 3
    // How many connections to one door can arrive at the same moment without a wait.
    private static let waitingAtOnce = 4
    private static let longestWait: TimeInterval = 10

    private struct Offer {
        let take: @Sendable (Int32) -> Void
        // One more for each time that havend agreed. A message that waits from an earlier time is over.
        var round = 0
    }

    private let connect: Connect
    // The wait before the next offer. It doubles after each offer that nobody takes, such as on a Mac
    // with Portal and without Haven.
    private let shortestWait: TimeInterval
    private let queue = DispatchQueue(label: "haven.localservice.client")
    private let lock = NSLock()
    private var connection: xpc_connection_t?
    private var offers: [LocalDoor: Offer] = [:]
    private var triesAgain = false
    private var wait: TimeInterval

    package init(shortestWait: TimeInterval = 1, connect: @escaping Connect) {
        self.shortestWait = shortestWait
        self.connect = connect
        wait = shortestWait
    }

    // MARK: - A connection to a door

    // The error is ENOENT when nobody is behind the door, as for a socket that does not exist.
    package func open(_ door: LocalDoor) throws -> Int32 {
        for _ in 0..<Self.mostTries {
            guard let answer = ask(.open, door) else {
                throw SystemError("connect", code: ETIMEDOUT)
            }
            // havend stopped before its answer, for example after an update. macOS starts it again.
            if xpc_equal(answer, XPC_ERROR_CONNECTION_INTERRUPTED) {
                continue
            }
            guard let socket = LocalMessage.takeSocket(from: answer) else {
                break
            }
            return socket
        }
        throw SystemError("connect", code: ENOENT)
    }

    private func ask(_ kind: LocalMessage.Kind, _ door: LocalDoor) -> xpc_object_t? {
        let done = DispatchSemaphore(value: 0)
        let result = Answer()
        xpc_connection_send_message_with_reply(openConnection(), LocalMessage.make(kind, door), nil) { answer in
            result.set(answer)
            done.signal()
        }
        guard done.wait(timeout: .now() + Self.answerTime) == .success else {
            return nil
        }
        return result.value
    }

    private final class Answer: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: xpc_object_t?

        var value: xpc_object_t? { lock.withLock { stored } }

        func set(_ answer: xpc_object_t) {
            lock.withLock { stored = answer }
        }
    }

    // MARK: - A door of this program

    // `take` gets one end of each new connection to this door, on a queue of this client. This client
    // offers the door again after each new start of havend. The result tells if havend agrees now.
    @discardableResult
    package func offer(_ door: LocalDoor, take: @escaping @Sendable (Int32) -> Void) -> Bool {
        lock.withLock { offers[door] = Offer(take: take) }
        guard let answer = ask(.offer, door), LocalMessage.isTaken(answer) else {
            offerLater()
            return false
        }
        havendAgreed(to: door)
        return true
    }

    package func withdraw(_ door: LocalDoor) {
        guard lock.withLock({ offers.removeValue(forKey: door) }) != nil else {
            return
        }
        xpc_connection_send_message(openConnection(), LocalMessage.make(.withdraw, door))
    }

    private func havendAgreed(to door: LocalDoor) {
        let round: Int? = lock.withLock {
            wait = shortestWait
            offers[door]?.round += 1
            return offers[door]?.round
        }
        guard let round else {
            return
        }
        for _ in 0..<Self.waitingAtOnce {
            waitForTheNext(door, round: round)
        }
    }

    private func waitForTheNext(_ door: LocalDoor, round: Int) {
        xpc_connection_send_message_with_reply(openConnection(), LocalMessage.make(.next, door), queue) { [weak self] answer in
            let socket = LocalMessage.takeSocket(from: answer)
            guard let self, let offer = lock.withLock({ self.offers[door] }) else {
                socket.map(Descriptor.close)
                return
            }
            // A connection counts also when havend used a message of an earlier round for it.
            if let socket {
                offer.take(socket)
            }
            guard offer.round == round else {
                return
            }
            guard socket == nil else {
                waitForTheNext(door, round: round)
                return
            }
            // After an error of the connection, `handle` offers each door again. Without an error, havend
            // does not know this door anymore.
            if xpc_get_type(answer) != XPC_TYPE_ERROR {
                offerLater()
            }
        }
    }

    private func offerEachDoor() {
        for door in lock.withLock({ Array(offers.keys) }) {
            xpc_connection_send_message_with_reply(openConnection(), LocalMessage.make(.offer, door), queue) { [weak self] answer in
                guard LocalMessage.isTaken(answer) else {
                    self?.offerLater()
                    return
                }
                self?.havendAgreed(to: door)
            }
        }
    }

    private func offerLater() {
        let delay: TimeInterval? = lock.withLock {
            guard !triesAgain, !offers.isEmpty else {
                return nil
            }
            triesAgain = true
            defer { wait = min(wait * 2, Self.longestWait) }
            return wait
        }
        guard let delay else {
            return
        }
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.lock.withLock { self?.triesAgain = false }
            self?.offerEachDoor()
        }
    }

    // MARK: - The XPC connection

    private func openConnection() -> xpc_connection_t {
        lock.withLock {
            if let connection {
                return connection
            }
            let new = connect(queue)
            xpc_connection_set_event_handler(new) { [weak self] event in
                self?.handle(event, from: new)
            }
            xpc_connection_activate(new)
            connection = new
            return new
        }
    }

    private func handle(_ event: xpc_object_t, from source: xpc_connection_t) {
        guard xpc_get_type(event) == XPC_TYPE_ERROR else {
            return
        }
        // After an interruption, the same connection reaches the next havend.
        guard !xpc_equal(event, XPC_ERROR_CONNECTION_INTERRUPTED) else {
            offerEachDoor()
            return
        }
        // macOS does not know havend: Haven is off in Login Items, or an update registers it again.
        lock.withLock {
            if connection === source {
                connection = nil
            }
        }
        offerLater()
    }
}

// The way of a client to the socket of the daemon, of Portal or of a session.
package enum LocalConnection {
    package static func open(to socket: URL) throws -> Int32 {
        let paths = HavenPaths.standard(environment: [:])
        #if DEBUG
        guard let door = LocalDoor(socket: socket, of: paths), let service = LocalServiceClient.forHaven(at: paths) else {
            return try UnixSocket.connect(to: socket)
        }
        #else
        guard let door = LocalDoor(socket: socket, of: paths), let service = LocalServiceClient.forHaven(at: paths) else {
            throw SystemError("connect", code: ENOENT)
        }
        #endif
        return try service.open(door)
    }
}
#endif
