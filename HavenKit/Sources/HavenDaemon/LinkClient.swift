import Darwin
import Foundation
import HavenCore
import HavenLink
import HavenNoise
import HavenWire

// One end of a connection of the daemon: the socket of a client, or the socket of a keeper behind
// a session connection. It never waits for the other side. What the other side cannot take yet
// stays in the outbox.
final class Endpoint {
    static let closeWait = Duration.seconds(2)
    private static let drainReads = 16

    let descriptor: Int32
    private(set) var outbox = Outbox()
    private(set) var isClosed = false
    private var closingSince: ContinuousClock.Instant?
    private var writingEnded = false
    private var writeFailed = false

    init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    deinit {
        close()
    }

    var isClosing: Bool { closingSince != nil }

    // True while this end takes new bytes to send.
    var isOpen: Bool { !isClosed && !isClosing && !writeFailed }

    func send(_ bytes: [UInt8]) {
        guard isOpen else {
            return
        }
        outbox.append(bytes)
    }

    // A failed write means that the other side is gone. Its last bytes can still wait to be read,
    // such as the end of the program. So the read decides when this end closes.
    func flush() {
        guard !isClosed, !outbox.isEmpty else {
            return
        }
        if outbox.write(to: descriptor) == .failed {
            outbox = Outbox()
            writeFailed = true
        }
    }

    // For the end after the last message. The other side can lose that message when this side
    // closes while bytes of the other side wait unread. So this side does three things:
    // 1. It sends what waits.
    // 2. It tells the other side that nothing more comes.
    // 3. It reads until the other side closes, with a time limit.
    func finish(now: ContinuousClock.Instant) {
        guard !isClosed, closingSince == nil else {
            return
        }
        closingSince = now
        continueClosing(now: now)
    }

    func continueClosing(now: ContinuousClock.Instant) {
        guard !isClosed, let closingSince else {
            return
        }
        if now >= closingSince + Self.closeWait {
            close()
            return
        }
        if outbox.isEmpty, !writingEnded {
            shutdown(descriptor, SHUT_WR)
            writingEnded = true
        }
    }

    var closingDeadline: ContinuousClock.Instant? {
        isClosed ? nil : closingSince.map { $0 + Self.closeWait }
    }

    // Reads and drops what the other side still sends while this side closes.
    func drain(using buffer: inout [UInt8]) {
        guard !isClosed else {
            return
        }
        for _ in 0..<Self.drainReads {
            switch Descriptor.read(descriptor, into: &buffer) {
            case .bytes:
                continue
            case .wouldBlock:
                return
            case .closed, .failed:
                close()
                return
            }
        }
    }

    func close() {
        guard !isClosed else {
            return
        }
        isClosed = true
        Descriptor.close(descriptor)
    }
}

// One connection of a client to the daemon.
final class LinkClient {
    enum Stage {
        // Connected. The first message did not arrive yet.
        case greeting
        // A new device sent its `hello` with a commitment to its value for the check number, and Haven sent
        // its own value. The user sees the device only after its value arrived.
        case provingItsCheckNumber(NewDevice, commitment: Data, value: CheckNumberValue)
        // A new device sent its `hello`. It waits until the user confirms it at the Mac.
        case waitingForConfirmation
        // The control connection, after `hello`.
        case control
        // A session connection, after `open session`. The daemon passes each byte on between the
        // client and this keeper.
        case relay(Endpoint)
    }

    // What a new device said in its `hello`.
    struct NewDevice {
        let name: String
        let kind: DeviceKind
        let key: NoisePublicKey
        // The number of the pairing whose code it used.
        let pairing: Int
    }

    enum Origin: Equatable {
        // A program on the Mac with Haven, through the local socket.
        case local
        // A connection over the network. Its first message did not arrive yet, or it did not fit.
        case stranger
        // A device with the code of the pairing with this number. The user did not confirm it yet.
        case newDevice(NoisePublicKey, pairing: Int)
        // A paired device, with its id in the list of devices.
        case device(UUID)
        // A different person, with their id in the list of people. They get only the sessions that the
        // user shares with them, and they can change nothing.
        case person(UUID)
    }

    // The network side of a connection of a device.
    struct Network {
        let peer: NetworkAddress
        // The address of Haven that the device connected to.
        let address: NetworkAddress
        var frames = NoiseFrameReader()
        // Nil until the first message of the device got an answer.
        var transport: NoiseTransport?
        // The exchange of a Mac with the code of 6 numbers, while Haven waits for its second
        // message. Such a connection never gets a transport: the Mac connects again after it.
        var exchange: DeviceAccess.Exchange?
        // True after the first encrypted message of the device that opens. Somebody can send the
        // first message of the handshake of a device again. Only the message after it proves
        // that the other side has the key of the device.
        var hasProvedItsKey = false
        // The device must send its first message of the handshake and its first message after it
        // before this moment.
        var greetingDeadline: ContinuousClock.Instant?
    }

    let endpoint: Endpoint
    var decoder = LinkDecoder()
    var stage = Stage.greeting
    var origin: Origin
    var network: Network?
    var isWatching = false
    // True for a client that knows the message `templates changed`, from its `hello`.
    var followsTemplates = false
    // True for a client that knows the message `colors and font changed`, from its `hello`.
    var followsColorsAndFont = false
    // True for a Haven app on the Mac that can write a note to iCloud, from its `hello`.
    var writesNotes = false
    // True for a client that knows the message `settings changed`, from its `hello`.
    var followsSettings = false
    // True for a client that knows the message `awake changed`, from its `hello`.
    var followsAwake = false
    // True for a client that knows the message `project order changed`, from its `hello`.
    var followsProjectOrder = false
    // True for a client that knows the message `sharing changed`, from its `hello`.
    var followsSharing = false
    // The sessions that this Portal shows while nobody can see its window. Empty while the user is there.
    var unwatchedSessions: Set<SessionID> = []
    // The session of a session connection.
    var openedSession: SessionID?
    // The session that a person looks at on this connection.
    var watchedSession: SessionID?
    // The bytes that a person sent on this connection. They do not go to the session.
    var ignoredBytes = 0
    // The messages that a person sent on this connection.
    var messagesOfAPerson = 0
    // What a person got last about each shared session. A change that they cannot see is no news for them.
    var toldAboutSessions: [SessionID: SessionSummary] = [:]
    // True for a Haven app on the Mac that shows a pairing of the haven tool, from its `hello`.
    var showsPairings = false
    var name: String
    // The app of a client on the Mac, from its `hello`. A session connection has no `hello`.
    var app: ClientApp?
    // The process of a client on the Mac. A session connection of Portal has the process of the
    // control connection of Portal.
    let process: PeerProcess?
    // The program of a client on the Mac, by its signature. Nil for a client of the socket.
    let program: LocalProgram?

    init(descriptor: Int32) {
        endpoint = Endpoint(descriptor: descriptor)
        origin = .local
        name = "a client"
        process = UnixSocket.peerProcess(descriptor)
        program = nil
    }

    init(descriptor: Int32, program: LocalProgram) {
        endpoint = Endpoint(descriptor: descriptor)
        origin = .local
        name = "a client"
        process = nil
        self.program = program
    }

    init(descriptor: Int32, peer: NetworkAddress, address: NetworkAddress, greetingDeadline: ContinuousClock.Instant) {
        endpoint = Endpoint(descriptor: descriptor)
        origin = .stranger
        network = Network(peer: peer, address: address, greetingDeadline: greetingDeadline)
        name = "a device at \(peer)"
        process = nil
        program = nil
    }

    func canSayThatItIs(_ app: ClientApp) -> Bool {
        switch program {
        case nil: true
        case .havenApp: app == .havenApp
        case .portal: app == .portal
        case .tool: app == .tool
        case .keeper: false
        }
    }

    // True for the control connection of Portal on the Mac with Haven.
    var isLocalPortal: Bool {
        isLocal && app == .portal
    }

    // True for a connection of Portal on the Mac without a `hello`. The signature tells it, or for a
    // client of the socket one of these processes.
    func isSessionConnection(ofOneOf processes: Set<PeerProcess>) -> Bool {
        guard isLocal, app == nil else {
            return false
        }
        guard let process else {
            return program == .portal
        }
        return processes.contains(process)
    }

    // True for a window on the Mac of this control connection of Portal.
    func isWindow(onTheMacOf portal: LinkClient) -> Bool {
        guard portal.isLocal else {
            return device != nil && device == portal.device
        }
        return isSessionConnection(ofOneOf: Set([portal.process].compactMap { $0 }))
    }

    var keeper: Endpoint? {
        guard case .relay(let keeper) = stage else {
            return nil
        }
        return keeper
    }

    var isGone: Bool {
        endpoint.isClosed && (keeper?.isClosed ?? true)
    }

    var isLocal: Bool {
        origin == .local
    }

    var device: UUID? {
        guard case .device(let id) = origin else {
            return nil
        }
        return id
    }

    var person: UUID? {
        guard case .person(let id) = origin else {
            return nil
        }
        return id
    }

    // A program on the Mac with Haven or a paired device. Only these get the data of the user and can
    // change something.
    var isOfTheUser: Bool {
        isLocal || device != nil
    }

    // True after the first message that fits: `hello` or `open session`. A new device must also send its
    // value for the check number.
    var hasGreeted: Bool {
        switch stage {
        case .greeting, .provingItsCheckNumber: false
        case .waitingForConfirmation, .control, .relay: true
        }
    }

    func send(_ message: LinkMessage) {
        send(LinkFrame.encode(message))
    }

    // Sends content to the client. On a network connection, the content is encrypted first.
    // Before the handshake is done, nothing goes to the other side.
    func send(_ content: [UInt8]) {
        guard network != nil else {
            endpoint.send(content)
            return
        }
        guard endpoint.isOpen, let sealed = try? network?.transport?.seal(content) else {
            return
        }
        endpoint.send(sealed)
    }
}
