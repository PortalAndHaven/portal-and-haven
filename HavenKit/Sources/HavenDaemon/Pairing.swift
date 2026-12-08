import HavenCore
import HavenWire

// One code of "Add a device". The user starts it at the Mac. The code works for 5 minutes. A new
// device must know it to connect. The code stops after five wrong tries. So nobody can try each
// code.
struct Pairing {
    static let lifetime = Duration.seconds(5 * 60)
    static let mostWrongTries = 5

    let code: [UInt8]
    let expiresAt: ContinuousClock.Instant
    private(set) var wrongTries = 0

    init(code: [UInt8] = SecureLink.newCode(), now: ContinuousClock.Instant) {
        self.code = code
        expiresAt = now + Self.lifetime
    }

    var hasTooManyWrongTries: Bool {
        wrongTries >= Self.mostWrongTries
    }

    func accepts(now: ContinuousClock.Instant) -> Bool {
        now < expiresAt && !hasTooManyWrongTries
    }

    mutating func countWrongTry() {
        wrongTries += 1
    }
}

// Counts the connections of each address that did not come from a paired device. An address with
// too many of them in a short time must wait. So a program on the network cannot try keys or
// codes without end.
struct TryLimiter {
    static let mostFailures = 10
    static let window = Duration.seconds(60)

    private var failures: [NetworkAddress: [ContinuousClock.Instant]] = [:]

    mutating func countFailure(of address: NetworkAddress, now: ContinuousClock.Instant) {
        failures[address, default: []].append(now)
    }

    mutating func isBlocked(_ address: NetworkAddress, now: ContinuousClock.Instant) -> Bool {
        forgetOldFailures(now: now)
        return (failures[address]?.count ?? 0) >= Self.mostFailures
    }

    private mutating func forgetOldFailures(now: ContinuousClock.Instant) {
        for (address, moments) in failures {
            let recent = moments.filter { now - $0 < Self.window }
            failures[address] = recent.isEmpty ? nil : recent
        }
    }
}
