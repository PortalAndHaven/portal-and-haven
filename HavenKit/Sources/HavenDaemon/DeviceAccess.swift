import Darwin
import Foundation
import HavenCore
import HavenLink
import HavenNoise
import HavenWire
import SystemConfiguration

enum DeviceAccessError: Error, Equatable, CustomStringConvertible {
    case noKey
    case noAddress
    case deviceNotSaved

    var description: String {
        switch self {
        case .deviceNotSaved: "Haven couldn't save the new device in the keychain of this Mac, so it wasn't added. Try again."
        case .noKey: "Haven can't read its security key right now, so it can't add a device."
        case .noAddress: "Haven has no network address to use right now. Check that this Mac is on a network and that an address is turned on in Haven's settings."
        }
    }
}

// Decides which device comes in over the network: on which addresses the daemon listens, which
// first message of a device gets an answer, and which code a new device needs.
//
// A device that Haven does not know gets no answer at all. So a program on the network learns
// nothing from Haven, also not that Haven is there.
final class DeviceAccess {
    // What a device gets after a first message that fits: the answer for the socket and the keys
    // of the connection.
    struct Admission {
        let answer: [UInt8]
        let transport: NoiseTransport
        let device: NoisePublicKey
        // True for a new device that used the code of the pairing.
        let isNew: Bool
    }

    // The addresses of the test variable, or nil for the addresses of the settings.
    struct FixedAddress: Equatable {
        let address: NetworkAddress
        let port: UInt16

        init?(_ text: String?) {
            guard let parts = text?.split(separator: ":"), parts.count == 2, let address = NetworkAddress(String(parts[0])), let port = UInt16(parts[1]) else {
                return nil
            }
            self.address = address
            self.port = port
        }
    }

    private struct Listener {
        let address: HavenAddress
        let descriptor: Int32
        let port: UInt16
    }

    private static let backlog: Int32 = 16

    private let keyStore: HavenKeyStore
    private let fixedAddress: FixedAddress?
    private let standardPort: UInt16
    private let log: (String) -> Void
    private var keys: HavenKeys?
    private var key: NoisePrivateKey? { keys?.key }
    private var keyProblem: String?
    private var listenProblems: [NetworkAddress: String] = [:]
    private var listeners: [Listener] = []
    private var limiter = TryLimiter()
    private var pairing: Pairing?

    init(keyStore: HavenKeyStore, fixedAddress: FixedAddress?, port: UInt16, log: @escaping (String) -> Void) {
        self.keyStore = keyStore
        self.fixedAddress = fixedAddress
        standardPort = port
        self.log = log
    }

    deinit {
        close()
    }

    func close() {
        for listener in listeners {
            Descriptor.close(listener.descriptor)
        }
        listeners.removeAll()
    }

    // MARK: - The addresses

    // What the last `update` found: each connection of the Mac that the devices can use.
    private(set) var networks: [HavenNetwork] = []

    var descriptors: [Int32] { listeners.map(\.descriptor) }

    var addresses: [HavenAddress] { listeners.map(\.address) }

    var port: UInt16? { listeners.first?.port }

    // The name that macOS gives this Mac on the local network. It stays the same when an address
    // changes. A VPN does not know it.
    var localName: String? {
        guard addresses.contains(where: { $0.kind == .homeNetwork }) else {
            return nil
        }
        return SCDynamicStoreCopyLocalHostName(nil).map { "\($0).local" }
    }

    // Opens and closes sockets until the daemon listens on each address that the settings ask
    // for and that the Mac has now. An address comes and goes, for example with a VPN. So the
    // loop of the daemon calls this each few seconds.
    //
    // Gives the addresses on which the daemon stopped to listen. A device that came in on such
    // an address must lose its connection. `pairedDevices` are the devices of the state file.
    @discardableResult
    func update(settings: HavenSettings, pairedDevices: Set<NoisePublicKey> = [], local: [LocalAddress] = LocalAddress.current()) -> [NetworkAddress] {
        loadKeys(devicesOfBefore: pairedDevices)
        let wanted = key == nil ? [] : wantedAddresses(settings: settings, local: local)

        let closed = listeners.filter { !wanted.contains($0.address) }
        for listener in closed {
            log("Haven does not listen on \(listener.address.address) anymore.")
            Descriptor.close(listener.descriptor)
        }
        listeners.removeAll { !wanted.contains($0.address) }

        listenProblems = listenProblems.filter { wanted.map(\.address).contains($0.key) }
        for address in wanted where !listeners.contains(where: { $0.address == address }) {
            do {
                let descriptor = try TCPSocket.listen(on: address.address, port: fixedAddress?.port ?? standardPort, backlog: Self.backlog)
                listeners.append(Listener(address: address, descriptor: descriptor, port: try TCPSocket.port(of: descriptor)))
                listenProblems[address.address] = nil
                log("Haven listens for devices on \(address.address).")
            } catch {
                // The next try comes in a few seconds. The log gets a problem only one time.
                if listenProblems[address.address] != "\(error)" {
                    listenProblems[address.address] = "\(error)"
                    log("Haven cannot listen on \(address.address): \(error)")
                }
            }
        }
        networks = usableNetworks(local: local).map { network in
            var network = network
            network.isListening = listeners.contains { $0.address.address == network.address }
            return network
        }
        return closed.map(\.address.address)
    }

    // Each connection of the Mac that the devices can use, also one that the settings leave out.
    // The home network is Wi-Fi or a cable. macOS gives these the names en0, en1 and so on. A
    // network of a virtual machine has a different name and is left out.
    static func networks(local: [LocalAddress]) -> [HavenNetwork] {
        let home = local.filter { !$0.isTunnel && $0.interface.hasPrefix("en") }
        let vpn = local.filter(\.isTunnel)
        return home.map { HavenNetwork(kind: .homeNetwork, address: $0.address, interface: $0.interface, isListening: false) }
            + vpn.map { HavenNetwork(kind: .vpn, address: $0.address, interface: $0.interface, isListening: false) }
    }

    static func addresses(settings: HavenSettings, local: [LocalAddress]) -> [HavenAddress] {
        networks(local: local)
            .filter { $0.kind == .homeNetwork ? settings.listensOnHomeNetwork : settings.listensOnVPN }
            .map { HavenAddress(kind: $0.kind, address: $0.address) }
    }

    private func usableNetworks(local: [LocalAddress]) -> [HavenNetwork] {
        if let fixedAddress {
            return [HavenNetwork(kind: .homeNetwork, address: fixedAddress.address, interface: "lo0", isListening: false)]
        }
        return Self.networks(local: local)
    }

    private func wantedAddresses(settings: HavenSettings, local: [LocalAddress]) -> [HavenAddress] {
        if let fixedAddress {
            return [HavenAddress(kind: .homeNetwork, address: fixedAddress.address)]
        }
        return Self.addresses(settings: settings, local: local)
    }

    // The keychain can be closed for a moment after a restart of the Mac. So a failed read gets a
    // new try at the next update.
    private func loadKeys(devicesOfBefore: Set<NoisePublicKey>) {
        guard keys == nil else {
            return
        }
        do {
            keys = try keyStore.loadOrCreate(devicesOfBefore: devicesOfBefore)
            keyProblem = nil
        } catch {
            logOnce(error)
        }
    }

    private func logOnce(_ error: any Error) {
        if keyProblem != "\(error)" {
            keyProblem = "\(error)"
            log("\(error)")
        }
    }

    // MARK: - The devices that Haven paired itself

    // Nil while Haven cannot read its keys. No device can connect then.
    var knownDevices: Set<NoisePublicKey>? { keys?.devices }

    // True when this start made the key of Haven.
    var hasANewKey: Bool { keys?.isNew == true }

    // The same for the people with whom the user shared a session.
    var knownPeople: Set<NoisePublicKey>? { keys?.people }

    // A new device gets access only when its key is in the store. A key is a device of the user or a
    // different person, and never both.
    func remember(_ key: NoisePublicKey, asAPerson isAPerson: Bool = false) throws {
        guard let known = keys else {
            throw DeviceAccessError.noKey
        }
        var changed = known
        if isAPerson {
            changed.devices.remove(key)
            changed.people.insert(key)
        } else {
            changed.people.remove(key)
            changed.devices.insert(key)
        }
        guard changed.devices != known.devices || changed.people != known.people else {
            return
        }
        do {
            try keyStore.save(changed)
        } catch {
            log("\(error)")
            throw DeviceAccessError.deviceNotSaved
        }
        keys = changed
    }

    // A removed device must not come back with an older state file. When the store takes no change now,
    // the next call tries again.
    func forgetEachKey(exceptDevices paired: Set<NoisePublicKey>, andPeople people: Set<NoisePublicKey>) {
        guard var changed = keys, !changed.devices.isSubset(of: paired) || !changed.people.isSubset(of: people) else {
            return
        }
        changed.devices.formIntersection(paired)
        changed.people.formIntersection(people)
        do {
            try keyStore.save(changed)
            keys = changed
            keyProblem = nil
        } catch {
            logOnce(error)
        }
    }

    // MARK: - New connections

    // The next connection that waits on a socket of `descriptors`, with the address of Haven that
    // it came in on. Nil when no connection waits. An address with too many failed tries gets a
    // close at once.
    func accept(_ listener: Int32, now: ContinuousClock.Instant) throws -> (descriptor: Int32, peer: NetworkAddress, address: NetworkAddress)? {
        guard let address = listeners.first(where: { $0.descriptor == listener })?.address.address else {
            return nil
        }
        while let connection = try TCPSocket.accept(listener) {
            guard !limiter.isBlocked(connection.peer, now: now) else {
                Descriptor.close(connection.descriptor)
                continue
            }
            return (connection.descriptor, connection.peer, address)
        }
        return nil
    }

    // A connection that did not come from a paired device, or that sent nothing that fits.
    func countFailure(of peer: NetworkAddress, now: ContinuousClock.Instant) {
        limiter.countFailure(of: peer, now: now)
    }

    // Reads the first message of a device, without its length. Nil means: close the connection
    // without an answer.
    func admit(_ opening: [UInt8], isPaired: (NoisePublicKey) -> Bool, now: ContinuousClock.Instant) -> Admission? {
        guard let key, let kind = SecureLinkServer.kind(ofOpening: opening) else {
            return nil
        }

        switch kind {
        case .device:
            guard var handshake = try? SecureLinkServer(opening: opening, kind: .device, key: key), isPaired(handshake.device) else {
                return nil
            }
            return admission(&handshake, isNew: false)
        case .pairing:
            guard let current = pairing, current.accepts(now: now) else {
                return nil
            }
            if var handshake = try? SecureLinkServer(opening: opening, kind: .pairing, key: key, code: current.code) {
                return admission(&handshake, isNew: true)
            }
            // A Mac that passed the exchange with the code of 6 numbers has a code of its own.
            if let exchanged = current.exchangedCode(now: now), var handshake = try? SecureLinkServer(opening: opening, kind: .pairing, key: key, code: exchanged) {
                pairing?.useExchangedCode()
                return admission(&handshake, isNew: true)
            }
            // This is no wrong try. Nobody can guess 32 random bytes, and each program on the network
            // could stop the code with some messages that fit nothing.
            return nil
        }
    }

    // MARK: - A Mac with the code of 6 numbers

    // One exchange with a Mac, between its first and its second message.
    struct Exchange {
        fileprivate let server: CodePairingServer
        // The code that showed at the start. A new code stops the exchange of the code before it.
        fileprivate let pairing: [UInt8]

        // The bytes for the socket after the first message of the Mac.
        var offer: [UInt8] { server.offer }
    }

    // Reads the first message of a Mac that asks for the exchange, without its length. Nil means:
    // close the connection without an answer. Haven answers only while a code works, and its
    // answer has no name and no key of the Haven.
    func startExchange(_ opening: [UInt8], now: ContinuousClock.Instant) -> Exchange? {
        guard key != nil, let current = pairing, current.acceptsAnExchange(now: now), let server = try? CodePairingServer(opening: opening, code: current.macCode) else {
            return nil
        }
        return Exchange(server: server, pairing: current.code)
    }

    // Reads the second message of that Mac, without its length. Nil means: close the connection
    // without an answer. A Mac without the code is one wrong try. With the code, the Mac gets
    // what a QR code gives an iPhone, and a pairing code for its next connection.
    func finishExchange(_ exchange: Exchange, answer: [UInt8], haven: HavenInfo, now: ContinuousClock.Instant) -> [UInt8]? {
        guard let key, let port, !addresses.isEmpty, let current = pairing, current.code == exchange.pairing, current.acceptsAnExchange(now: now) else {
            return nil
        }
        let contact = HavenContact(haven: haven, key: key.publicKey, addresses: addresses, port: port, showsCheckNumber: true, takesCommitment: true, isForAPerson: current.isForAPerson ? true : nil)
        guard let result = try? exchange.server.result(answer: answer, contact: contact) else {
            pairing?.countWrongTry()
            return nil
        }
        pairing?.exchangePassed(giving: result.pairingCode, now: now)
        return result.bytes
    }

    private func admission(_ handshake: inout SecureLinkServer, isNew: Bool) -> Admission? {
        guard let answer = try? handshake.answer() else {
            return nil
        }
        return Admission(answer: answer.bytes, transport: answer.transport, device: handshake.device, isNew: isNew)
    }

    // MARK: - Pairing

    // True when the code got too many wrong tries. It accepts no device anymore.
    var pairingHasTooManyWrongTries: Bool {
        pairing?.hasTooManyWrongTries ?? false
    }

    func acceptsNewDevice(now: ContinuousClock.Instant) -> Bool {
        pairing?.accepts(now: now) ?? false
    }

    // The code of 6 numbers that shows next to the QR code. Nil when no code shows.
    var macCode: String? {
        pairing?.macCode
    }

    // Makes a new code. The code before it stops. `isForAPerson` changes only the texts of the other side.
    func startPairing(haven: HavenInfo, isForAPerson: Bool = false, now: ContinuousClock.Instant) throws -> PairingInvitation {
        guard let key else {
            throw DeviceAccessError.noKey
        }
        guard let port, !addresses.isEmpty else {
            throw DeviceAccessError.noAddress
        }

        let new = Pairing(isForAPerson: isForAPerson, now: now)
        pairing = new
        return PairingInvitation(
            haven: haven,
            key: key.publicKey,
            addresses: addresses,
            port: port,
            code: Data(new.code).base64EncodedString(),
            showsCheckNumber: true,
            takesCommitment: true,
            isForAPerson: isForAPerson ? true : nil
        )
    }

    func endPairing() {
        pairing = nil
    }
}
