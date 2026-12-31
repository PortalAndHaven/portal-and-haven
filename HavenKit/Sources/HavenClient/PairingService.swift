import Foundation
import HavenCore
import HavenWire

// The Bonjour service that tells a Mac on the same network where "Add a device" of a Haven is.
// The drawing gives the user no field for an address. So Portal on a Mac must find the Haven by
// itself, and Bonjour is the way of macOS for that.
//
// The service has a random name and no data. It says only: a Haven on this network shows a code
// now, at this port.
public enum PairingService {
    // Haven Dev has its own type. So Portal Dev finds only Haven Dev.
    public static func type(for variant: HavenVariant = .current) -> String {
        switch variant {
        case .release: "_haven-pair._tcp"
        case .dev: "_haven-pair-dev._tcp"
        }
    }

    static func newName() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<12).map { _ in String(UInt8.random(in: 0...255, using: &generator), radix: 16) }.joined()
    }
}

// One Haven as Bonjour gives it: an address of its Mac and the port of its listener.
public struct FoundHaven: Hashable, Sendable {
    public let address: NetworkAddress
    public let port: UInt16

    public init(address: NetworkAddress, port: UInt16) {
        self.address = address
        self.port = port
    }
}

// What macOS says about a service that a program registered.
package enum ServiceAnswer: Equatable, Sendable {
    case registered
    // The user did not allow the local network for this app.
    case notAllowed
    case failed
}

package enum SearchEvent: Equatable, Sendable {
    // `service` is the name of the Bonjour service. A Mac with more networks gives one service with
    // more addresses.
    case found(FoundHaven, service: String)
    // The user did not allow the local network for this app.
    case notAllowed
    case failed
}

// A service or a search that runs until `cancel`.
package protocol ServiceHandle: AnyObject, Sendable {
    func cancel()
}

// Bonjour, as the announcer and the search need it. A test gives its own, because a test must
// not depend on the network or on a permission of macOS.
package protocol ServiceDirectory: Sendable {
    func register(type: String, name: String, port: UInt16, onAnswer: @escaping @Sendable (ServiceAnswer) -> Void) -> any ServiceHandle
    func search(type: String, onEvent: @escaping @Sendable (SearchEvent) -> Void) -> any ServiceHandle
}

// Keeps the Bonjour service of "Add a device" in step with the code of 6 numbers. The service
// exists only while such a code works. The program that registers the service is the only one
// that hears when macOS refuses it. So the Haven app registers it, and not the background
// program: the window must know when a Mac cannot find this Haven.
public final class PairingAnnouncer: @unchecked Sendable {
    public enum State: Equatable, Sendable {
        case off
        // macOS gave no answer yet. It can wait for the answer of the user to its question.
        case starting
        case on
        // The user did not allow the local network for Haven. A Mac cannot find this Haven.
        case notAllowed
        case failed
    }

    private let type: String
    private let directory: any ServiceDirectory
    private let onChange: @Sendable (State) -> Void
    private let lock = NSLock()
    // Held from a change of the state until `onChange` got it. The answer of macOS comes on a
    // different thread. Without this lock, its report can pass the report of the start, and
    // `onChange` then gets the older state last. A report can change the port again, so the
    // same thread can take this lock two times.
    private let reports = NSRecursiveLock()
    private var port: UInt16?
    private var registration: (any ServiceHandle)?
    // One more for each new registration. An answer for an earlier registration is too late.
    private var round = 0
    private var current = State.off

    public convenience init(variant: HavenVariant = .current, onChange: @escaping @Sendable (State) -> Void) {
        self.init(type: PairingService.type(for: variant), directory: BonjourDirectory(), onChange: onChange)
    }

    package init(type: String, directory: any ServiceDirectory, onChange: @escaping @Sendable (State) -> Void) {
        self.type = type
        self.directory = directory
        self.onChange = onChange
    }

    deinit {
        registration?.cancel()
    }

    public var state: State {
        lock.withLock { current }
    }

    // The port of the listener of Haven while a code of 6 numbers works. Nil when no such code
    // works: the service then goes away.
    public func announce(port: UInt16?) {
        let old = reports.withLock { () -> (any ServiceHandle)? in
            let (old, new) = lock.withLock { () -> ((any ServiceHandle)?, State?) in
                guard port != self.port else {
                    return (nil, nil)
                }
                self.port = port
                let old = start()
                return (old, current)
            }
            if let new {
                onChange(new)
            }
            return old
        }
        old?.cancel()
    }

    // macOS gives no news when the user allows the local network later. So a service that
    // macOS refused needs a new try. The state stays until macOS answers the new try. So a
    // window that tries again each few seconds does not show its warning on and off.
    public func tryAgain() {
        let old = lock.withLock { () -> (any ServiceHandle)? in
            guard port != nil, current == .notAllowed || current == .failed else {
                return nil
            }
            let kept = current
            let old = start()
            current = kept
            return old
        }
        old?.cancel()
    }

    // Starts the service for the port of now, or no service. Gives the registration before it,
    // which the caller must cancel outside the lock.
    private func start() -> (any ServiceHandle)? {
        let old = registration
        round += 1
        registration = nil
        guard let port else {
            current = .off
            return old
        }

        current = .starting
        let round = round
        registration = directory.register(type: type, name: PairingService.newName(), port: port) { [weak self] answer in
            self?.took(answer, of: round)
        }
        return old
    }

    private func took(_ answer: ServiceAnswer, of round: Int) {
        reports.withLock {
            let changed = lock.withLock { () -> State? in
                guard round == self.round else {
                    return nil
                }
                let new: State = switch answer {
                case .registered: .on
                case .notAllowed: .notAllowed
                case .failed: .failed
                }
                guard new != current else {
                    return nil
                }
                current = new
                return new
            }
            if let changed {
                onChange(changed)
            }
        }
    }
}

public enum CodePairingSearchError: Error, Equatable {
    // No Haven showed up in the search time. The cause can be a different network or a closed
    // "Add a device".
    case noHaven
    // A Haven showed up and it does not take this code. `guesses` is the number of Havens that got the
    // proof of the code, see `CodePairingRouteError.wrongCode`.
    case wrongCode(guesses: Int)
    // The user did not allow the local network for Portal.
    case notAllowed
    // See `CodePairingRouteError.havenIsTooOld`.
    case havenIsTooOld
}

// The way of Portal on a Mac from the code of 6 numbers to what a QR code gives an iPhone: it
// looks for each Haven on the network that shows a code now, and it does the exchange with each
// one until one has the code.
public struct CodePairingSearch: Sendable {
    public static let searchTime = Duration.seconds(10)
    // A Haven that refused the code is most likely the only Haven that shows a code. A second
    // Haven gets this time to show up. So a wrong code gives its answer fast.
    static let timeAfterARefusal = Duration.seconds(1)
    // macOS blocks each connection of an app to the local network while its question about the
    // local network for that app is on the screen. The first pairing of a Mac starts that
    // question. So a Haven that Portal could not reach gets a new try after this time, until the
    // search time is over.
    static let retryWait = Duration.seconds(1)

    private let type: String
    private let directory: any ServiceDirectory
    private let searchTime: Duration
    private let timeAfterARefusal: Duration
    private let retryWait: Duration
    private let pair: @Sendable (FoundHaven, String) throws -> PairingInvitation

    public init(variant: HavenVariant = .current) {
        self.init(type: PairingService.type(for: variant), directory: BonjourDirectory())
    }

    package init(
        type: String,
        directory: any ServiceDirectory,
        searchTime: Duration = CodePairingSearch.searchTime,
        timeAfterARefusal: Duration = CodePairingSearch.timeAfterARefusal,
        retryWait: Duration = CodePairingSearch.retryWait,
        pair: @escaping @Sendable (FoundHaven, String) throws -> PairingInvitation = { try CodePairingRoute.invitation(address: $0.address, port: $0.port, code: $1) }
    ) {
        self.type = type
        self.directory = directory
        self.searchTime = searchTime
        self.timeAfterARefusal = timeAfterARefusal
        self.retryWait = retryWait
        self.pair = pair
    }

    // Waits until a Haven has the code or the search time is over. The pairing of a new device
    // with the result must start at once: Haven keeps its pairing code for one minute.
    //
    // Each Haven that gets the proof of the code can check one guess with it. A false Haven can show up
    // many times, so the search stops after `mostGuesses`. A Haven that did not have the code gets no
    // second proof at a different address of its Mac. So one wrong code of the user counts one time.
    public func invitation(code: String, mostGuesses: Int = CodeTries.limit) throws -> PairingInvitation {
        let events = EventBox()
        let search = directory.search(type: type) { events.add($0) }
        defer { search.cancel() }

        let clock = ContinuousClock()
        var end = clock.now + searchTime
        // Each Haven that showed up, with the name of its service.
        var services: [FoundHaven: String] = [:]
        var servicesWithoutTheCode: Set<String> = []
        var retries: [FoundHaven: ContinuousClock.Instant] = [:]
        var wasRefused = false
        var guesses = 0
        var noInvitation: CodePairingSearchError {
            wasRefused ? .wrongCode(guesses: guesses) : .noHaven
        }

        func attempt(_ haven: FoundHaven) throws -> PairingInvitation? {
            guard let service = services[haven], !servicesWithoutTheCode.contains(service) else {
                return nil
            }
            do {
                return try pair(haven, code)
            } catch CodePairingRouteError.notReachable {
                retries[haven] = clock.now + retryWait
                return nil
            } catch CodePairingRouteError.wrongCode {
                guesses += 1
                servicesWithoutTheCode.insert(service)
            } catch CodePairingRouteError.havenIsTooOld {
                throw CodePairingSearchError.havenIsTooOld
            } catch {}
            wasRefused = true
            end = min(end, clock.now + timeAfterARefusal)
            return nil
        }

        while clock.now < end, guesses < mostGuesses {
            let nextRetry = retries.values.min().map { min($0, end) } ?? end
            guard let event = events.next(until: nextRetry, clock: clock) else {
                guard let due = retries.first(where: { clock.now >= $0.value })?.key else {
                    continue
                }
                retries[due] = nil
                if let invitation = try attempt(due) {
                    return invitation
                }
                continue
            }
            switch event {
            case .notAllowed:
                throw CodePairingSearchError.notAllowed
            case .failed:
                throw noInvitation
            case .found(let haven, let service):
                // A false answer of Bonjour must not send Portal to an address of the internet.
                guard haven.address.isPrivate, services[haven] == nil else {
                    continue
                }
                services[haven] = service
                if let invitation = try attempt(haven) {
                    return invitation
                }
            }
        }
        throw noInvitation
    }
}

// The events of a search, for the one thread that waits for them.
private final class EventBox: @unchecked Sendable {
    private let condition = NSCondition()
    private var events: [SearchEvent] = []

    func add(_ event: SearchEvent) {
        condition.withLock {
            events.append(event)
            condition.signal()
        }
    }

    // The next event, or nil when none came before the end.
    func next(until end: ContinuousClock.Instant, clock: ContinuousClock) -> SearchEvent? {
        condition.withLock {
            while events.isEmpty {
                let rest = end - clock.now
                guard rest > .zero, condition.wait(until: Date.now.addingTimeInterval(rest / .seconds(1))) else {
                    return events.isEmpty ? nil : events.removeFirst()
                }
            }
            return events.removeFirst()
        }
    }
}
