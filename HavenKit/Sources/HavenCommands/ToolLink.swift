import Foundation
import HavenClient
import HavenCore
import HavenLink
import HavenWire
import Synchronization

// A Haven that the haven tool can reach: the Haven on this Mac, or a Haven on a different Mac that
// Portal on this Mac is paired with.
enum HavenPlace: Equatable, Sendable {
    case thisMac
    case otherMac(LinkedHaven)

    var isThisMac: Bool {
        self == .thisMac
    }

    func route(_ paths: HavenPaths) -> HavenRoute {
        switch self {
        case .thisMac: .local(paths.daemonSocket)
        case .otherMac(let haven): .throughPortal(paths.portalSocket, haven: haven.id)
        }
    }

    // Without a name, the Haven on this Mac. The name of the Haven on this Mac works too.
    static func find(_ name: String?, paths: HavenPaths) async throws -> HavenPlace {
        guard let name else {
            return .thisMac
        }
        if let own = try? await ToolLink.open(.thisMac, paths: paths) {
            defer { own.close() }
            if let haven = own.snapshot.haven, haven.id.uuidString.lowercased() == name.lowercased() || haven.name.lowercased() == name.lowercased() {
                return .thisMac
            }
        }
        let havens = try await onAThread { try PortalSocket.havens(at: paths.portalSocket) }
        let haven = try Lookup.one(name, of: havens, kind: "Haven", list: "haven havens", id: \.id.uuidString, name: \.name)
        return .otherMac(haven)
    }
}

// One connection of the haven tool to a Haven. It follows the projects and the sessions while it is
// open. Each command of the tool and each call of the MCP server opens its own.
final class ToolLink: Sendable {
    private struct State {
        var snapshot = HavenSnapshot()
        // Why there is no connection.
        var problem: String?
    }

    private static let openTime = Duration.seconds(30)
    private static let checkTime = Duration.milliseconds(25)

    let place: HavenPlace
    let route: HavenRoute
    let connection: HavenConnection
    private let state = Mutex(State())

    private init(_ place: HavenPlace, paths: HavenPaths) {
        self.place = place
        route = place.route(paths)
        let hello = LinkHello(client: .tool, name: "haven", followsTemplates: true, followsColorsAndFont: true, followsProjectOrder: true)
        connection = HavenConnection(route: route, hello: hello, retryDelay: 1)
    }

    static func open(_ place: HavenPlace, paths: HavenPaths) async throws -> ToolLink {
        let link = ToolLink(place, paths: paths)
        do {
            try await link.start()
            return link
        } catch {
            link.close()
            throw error
        }
    }

    private func start() async throws {
        connection.onStatus = { [weak self] status in
            self?.state.withLock { state in
                switch status {
                case .connecting, .connected: state.problem = nil
                case .offline(HavenConnection.notRunning): state.problem = "Haven isn't running. Open the Haven app and try again."
                case .offline(let reason), .refused(let reason): state.problem = reason
                }
            }
        }
        connection.onChange = { [weak self] snapshot in
            self?.state.withLock { $0.snapshot = snapshot }
        }
        connection.start()
        guard try await wait(for: Self.openTime, until: { $0.isLoaded ? true : nil }) != nil else {
            throw CommandFailure("Haven didn't answer in time.")
        }
    }

    func close() {
        connection.stop()
    }

    var snapshot: HavenSnapshot {
        state.withLock { $0.snapshot }
    }

    // Waits until `value` gives a value. Nil when the time is over. It throws when there is no
    // connection for longer than `bridging`. The connection comes back by itself.
    func wait<Value>(for time: Duration, bridging longestBreak: Duration = .zero, until value: (HavenSnapshot) async throws -> Value?) async throws -> Value? {
        let clock = ContinuousClock()
        let start = clock.now
        let deadline = start + time
        while true {
            let state = state.withLock { $0 }
            if let problem = state.problem {
                guard clock.now < start + longestBreak else {
                    throw CommandFailure(problem)
                }
                try await Task.sleep(for: Self.checkTime)
                continue
            }
            if let found = try await value(state.snapshot) {
                return found
            }
            guard clock.now < deadline else {
                return nil
            }
            try await Task.sleep(for: Self.checkTime)
        }
    }
}

// The work of a socket can wait for a long time. It must not hold a thread of the async code.
func onAThread<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
    try await withCheckedThrowingContinuation { continuation in
        Thread.detachNewThread {
            continuation.resume(with: Result { try work() })
        }
    }
}

// A command of the tool has one thread. It waits for the async work.
func waitFor<Value: Sendable>(_ work: @escaping @Sendable () async throws -> Value) throws -> Value {
    let done = DispatchSemaphore(value: 0)
    let result = Mutex<Result<Value, any Error>?>(nil)
    Task.detached {
        let outcome: Result<Value, any Error>
        do {
            outcome = .success(try await work())
        } catch {
            outcome = .failure(error)
        }
        result.withLock { $0 = outcome }
        done.signal()
    }
    done.wait()
    return try result.withLock { $0! }.get()
}
