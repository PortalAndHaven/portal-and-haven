import HavenCore
import HavenWire

// One code of "Add a device". The user starts it at the Mac. The code works for 5 minutes. A new
// device must know it to connect.
//
// The code has two forms. The QR code holds 32 random bytes for an iPhone. A Mac has no camera
// for it, so the user types a code of 6 numbers there. Both forms stop after five wrong tries with 6
// numbers. So nobody can try each code.
struct Pairing {
    static let lifetime = Duration.seconds(5 * 60)
    static let mostWrongTries = 5
    // A Mac with the code of 6 numbers gets a pairing code of 32 bytes from its exchange. It
    // connects with that code directly after the exchange. So that code has a short life.
    static let exchangedCodeLifetime = Duration.seconds(60)

    let code: [UInt8]
    let macCode: String
    // True for a code of "Share a session". The other side shows different texts for it.
    let isForAPerson: Bool
    let expiresAt: ContinuousClock.Instant
    private(set) var wrongTries = 0
    // True after one exchange that passed. One code is for one Mac.
    private(set) var macCodeIsUsed = false
    private var exchangedCode: (bytes: [UInt8], expiresAt: ContinuousClock.Instant)?

    init(code: [UInt8] = SecureLink.newCode(), macCode: String = CodePairing.newCode(), isForAPerson: Bool = false, now: ContinuousClock.Instant) {
        self.code = code
        self.macCode = macCode
        self.isForAPerson = isForAPerson
        expiresAt = now + Self.lifetime
    }

    var hasTooManyWrongTries: Bool {
        wrongTries >= Self.mostWrongTries
    }

    func accepts(now: ContinuousClock.Instant) -> Bool {
        now < expiresAt && !hasTooManyWrongTries
    }

    func acceptsAnExchange(now: ContinuousClock.Instant) -> Bool {
        accepts(now: now) && !macCodeIsUsed
    }

    mutating func countWrongTry() {
        wrongTries += 1
    }

    mutating func exchangePassed(giving code: [UInt8], now: ContinuousClock.Instant) {
        macCodeIsUsed = true
        exchangedCode = (code, now + Self.exchangedCodeLifetime)
    }

    func exchangedCode(now: ContinuousClock.Instant) -> [UInt8]? {
        guard let exchangedCode, now < exchangedCode.expiresAt else {
            return nil
        }
        return exchangedCode.bytes
    }

    // The code from an exchange works for one connection.
    mutating func useExchangedCode() {
        exchangedCode = nil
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
