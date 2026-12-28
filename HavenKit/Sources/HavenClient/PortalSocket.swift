import Darwin
import Foundation
import HavenCore
import HavenLink
import HavenWire
import Synchronization

package enum PortalSocketError: Error, Equatable, CustomStringConvertible {
    case portalIsNotOpen
    case unexpectedAnswer

    package var description: String {
        switch self {
        case .portalIsNotOpen: "Portal isn't open on this Mac. Open Portal and try again."
        case .unexpectedAnswer: "Portal gave an unexpected answer. Update Portal and Haven to the latest version."
        }
    }
}

// The side of the haven tool of the socket of Portal for the Mac.
package enum PortalSocket {
    // Portal tries each address of a Haven, with some seconds for each one.
    private static let openTime: Int32 = 25_000
    // macOS can ask the user for Touch ID before Portal changes its lock.
    private static let answerTime: Int32 = 120_000

    package static func havens(at socket: URL) throws -> [LinkedHaven] {
        guard case .havens(let answer) = try answer(to: .havensRequest(HavensRequest(request: 1)), at: socket) else {
            throw PortalSocketError.unexpectedAnswer
        }
        return answer.havens
    }

    package static func settings(at socket: URL) throws -> PortalSettings {
        guard case .portalSettings(let answer) = try answer(to: .portalSettingsRequest(PortalSettingsRequest(request: 1)), at: socket) else {
            throw PortalSocketError.unexpectedAnswer
        }
        return answer.settings
    }

    package static func change(_ settings: SentPortalSettings, at socket: URL) throws {
        switch try answer(to: .changePortalSettings(ChangePortalSettings(request: 1, settings: settings)), at: socket) {
        case .done: return
        case .failed(let failure): throw HavenRequestError.failed(failure.reason)
        default: throw PortalSocketError.unexpectedAnswer
        }
    }

    // A socket that carries the messages of that Haven, as its own socket does on its Mac.
    static func open(_ haven: UUID, at socket: URL) throws -> Int32 {
        let descriptor = try connect(to: socket)
        do {
            guard case .havenOpened = try answer(to: .openHaven(OpenHaven(haven: haven)), on: descriptor, timeout: openTime) else {
                throw PortalSocketError.unexpectedAnswer
            }
            return descriptor
        } catch {
            Descriptor.close(descriptor)
            throw error
        }
    }

    private static func answer(to message: LinkMessage, at socket: URL) throws -> LinkMessage {
        let descriptor = try connect(to: socket)
        defer { Descriptor.close(descriptor) }
        return try answer(to: message, on: descriptor, timeout: answerTime)
    }

    private static func answer(to message: LinkMessage, on descriptor: Int32, timeout: Int32) throws -> LinkMessage {
        try Descriptor.writeAll(descriptor, LinkFrame.encode(message))
        var decoder = LinkDecoder()
        let answer = try SocketReading.nextMessage(from: descriptor, &decoder, timeout: timeout)
        if case .refused(let refusal) = answer {
            throw ConnectionError.refused(refusal.reason)
        }
        return answer
    }

    private static func connect(to socket: URL) throws -> Int32 {
        do {
            #if os(macOS)
            return try LocalConnection.open(to: socket)
            #else
            return try UnixSocket.connect(to: socket)
            #endif
        } catch let error as SystemError where error.code == ENOENT || error.code == ECONNREFUSED {
            throw PortalSocketError.portalIsNotOpen
        }
    }
}

#if os(macOS)
// The socket of Portal for the Mac, for the haven tool. The tool reaches a Haven on a different Mac
// through it, because macOS gives the keys of that Haven only to Portal. The tool also reads and
// changes the settings of Portal through it.
//
// Each connection has a thread of its own, because a connection to a different Mac takes time and
// then carries bytes until the tool closes it.
public final class PortalServer: Sendable {
    public struct Haven: Sendable {
        public var haven: LinkedHaven
        public var route: HavenRoute

        public init(haven: LinkedHaven, route: HavenRoute) {
            self.haven = haven
            self.route = route
        }
    }

    // What Portal gives and does. Each call comes from a thread of a connection.
    public struct Answers: Sendable {
        // Throws the reason when the tool may not reach another Mac right now.
        public var havens: @Sendable () async throws -> [Haven]
        public var settings: @Sendable () async -> PortalSettings
        // Throws the reason when Portal does not take the change.
        public var change: @Sendable (SentPortalSettings) async throws -> Void

        public init(
            havens: @escaping @Sendable () async throws -> [Haven],
            settings: @escaping @Sendable () async -> PortalSettings,
            change: @escaping @Sendable (SentPortalSettings) async throws -> Void
        ) {
            self.havens = havens
            self.settings = settings
            self.change = change
        }
    }

    // The connections of the tool to other Macs that carry bytes now.
    private struct OpenHavens {
        // One more for each time that Portal closes them all.
        var round = 0
        var sockets: [Int32: Int32] = [:]
    }

    private static let mostConnections = 64
    private static let firstMessageTime: Int32 = 5000

    private let paths: HavenPaths
    private let check: ClientCheck
    private let answers: Answers
    private let connections = Atomic<Int>(0)
    private let listener = Mutex<Int32?>(nil)
    private let openHavens = Mutex(OpenHavens())

    // The socket of Portal, or of Portal Dev for a debug build.
    public convenience init(answers: Answers) {
        self.init(paths: .standard(), check: .ofThisProgram(), answers: answers)
    }

    package init(paths: HavenPaths, check: ClientCheck, answers: Answers) {
        self.paths = paths
        self.check = check
        self.answers = answers
    }

    // The socket stays until the end of Portal. A tool that finds the file of a Portal that is
    // gone gets no connection.
    //
    // A signed Portal has no socket. havend passes each connection of the tool on, and macOS checked the
    // tool. A Mac without Haven also has no tool, so Portal then only looks for havend from time to time.
    public func start() throws {
        try paths.prepare()
        if let service = LocalServiceClient.forHaven(at: paths) {
            unlink(paths.portalSocket.path(percentEncoded: false))
            Thread.detachNewThread { [self] in
                service.offer(.portal) { [self] in take($0, isChecked: true) }
            }
            return
        }
        let descriptor = try UnixSocket.listen(at: paths.portalSocket)
        listener.withLock { $0 = descriptor }
        Thread.detachNewThread { [self] in
            acceptConnections(on: descriptor)
        }
    }

    package func stop() {
        listener.withLock { $0 = nil }
        // The thread that waits on the socket closes it. A connection wakes that thread.
        if let last = try? UnixSocket.connect(to: paths.portalSocket) {
            Descriptor.close(last)
        }
        unlink(paths.portalSocket.path(percentEncoded: false))
    }

    // Ends each connection of the tool to another Mac, also one that Portal is opening now. Portal calls
    // this when it locks. The thread of each connection then closes its sockets.
    public func closeOpenHavens() {
        openHavens.withLock { open in
            open.round += 1
            for (network, connection) in open.sockets {
                shutdown(network, SHUT_RDWR)
                shutdown(connection, SHUT_RDWR)
            }
        }
    }

    private func acceptConnections(on descriptor: Int32) {
        defer { Descriptor.close(descriptor) }
        while true {
            Descriptor.waitUntilReadable(descriptor)
            guard listener.withLock({ $0 }) == descriptor else {
                return
            }
            guard let connection = try? UnixSocket.accept(descriptor) else {
                continue
            }
            take(connection, isChecked: false)
        }
    }

    private func take(_ connection: Int32, isChecked: Bool) {
        guard connections.add(1, ordering: .relaxed).newValue <= Self.mostConnections else {
            connections.subtract(1, ordering: .relaxed)
            Descriptor.close(connection)
            return
        }
        Thread.detachNewThread { [self] in
            serve(connection, isChecked: isChecked)
            connections.subtract(1, ordering: .relaxed)
        }
    }

    // The first message of a refused client is read before the refusal goes out. A client can
    // lose the reason when the socket closes with bytes that nobody read.
    private func serve(_ connection: Int32, isChecked: Bool) {
        var decoder = LinkDecoder()
        guard let message = try? SocketReading.nextMessage(from: connection, &decoder, timeout: Self.firstMessageTime) else {
            Descriptor.close(connection)
            return
        }
        if !isChecked, let reason = check.refusal(for: connection) {
            finish(connection, with: .refused(LinkRefusal(reason: reason)))
            return
        }

        switch message {
        case .havensRequest(let request):
            switch havens() {
            case .success(let havens):
                finish(connection, with: .havens(LinkHavens(request: request.request, havens: havens.map(\.haven))))
            case .failure(let error):
                finish(connection, with: .refused(LinkRefusal(reason: error.localizedDescription)))
            }
        case .portalSettingsRequest(let request):
            let settings = wait { [answers] in await answers.settings() }
            finish(connection, with: .portalSettings(LinkPortalSettings(request: request.request, settings: settings)))
        case .changePortalSettings(let request):
            let failure = wait { [answers] () -> String? in
                do {
                    try await answers.change(request.settings)
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }
            finish(connection, with: failure.map { .failed(LinkFailure(request: request.request, reason: $0)) } ?? .done(LinkDone(request: request.request)))
        case .openHaven(let request):
            open(request.haven, for: connection)
        default:
            Descriptor.close(connection)
        }
    }

    private func havens() -> Result<[Haven], any Error> {
        wait { [answers] in
            do {
                return .success(try await answers.havens())
            } catch {
                return .failure(error)
            }
        }
    }

    private func open(_ id: UUID, for connection: Int32) {
        // Portal can lock while the connection to the other Mac opens. The round tells it.
        let round = openHavens.withLock { $0.round }
        let network: Int32
        do {
            guard let haven = try havens().get().first(where: { $0.haven.id == id }) else {
                finish(connection, with: .refused(LinkRefusal(reason: "Portal isn't paired with this Haven anymore.")))
                return
            }
            network = try haven.route.open()
        } catch {
            finish(connection, with: .refused(LinkRefusal(reason: (error as? LocalizedError)?.errorDescription ?? "\(error)")))
            return
        }
        let isOpen = openHavens.withLock { open in
            guard open.round == round else {
                return false
            }
            open.sockets[network] = connection
            return true
        }
        guard isOpen else {
            Descriptor.close(network)
            finish(connection, with: .refused(LinkRefusal(reason: "Portal closed this connection. Try again.")))
            return
        }
        guard (try? Descriptor.setNonBlocking(network)) != nil, (try? Descriptor.writeAll(connection, LinkFrame.encode(.havenOpened))) != nil else {
            forget(network)
            Descriptor.close(network)
            Descriptor.close(connection)
            return
        }
        BytePump.run(network: network, inner: connection, opened: { ([$0], isBroken: false) }, sealed: { $0 }, willClose: { forget(network) })
    }

    private func forget(_ network: Int32) {
        openHavens.withLock { $0.sockets[network] = nil }
    }

    private func finish(_ connection: Int32, with message: LinkMessage) {
        try? Descriptor.writeAll(connection, LinkFrame.encode(message))
        Descriptor.close(connection)
    }

    // The thread of a connection has nothing else to do. The work itself runs on the main actor of
    // Portal.
    private func wait<Value: Sendable>(for work: @escaping @Sendable () async -> Value) -> Value {
        let done = DispatchSemaphore(value: 0)
        let result = Mutex<Value?>(nil)
        Task {
            let value = await work()
            result.withLock { $0 = value }
            done.signal()
        }
        done.wait()
        return result.withLock { $0! }
    }
}
#endif
