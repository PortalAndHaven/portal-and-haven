import Darwin
import Foundation
import HavenCore
import HavenLink
import HavenNoise
import HavenWire

// The control connection of a client to the daemon, after the greeting. Portal, the Haven app and
// the haven tool use it. So it is public.
public final class DaemonConnection {
    public let descriptor: Int32
    // The first message of the daemon. For a device, it has the addresses of the Haven.
    public let welcome: LinkWelcome
    // The address of the Haven that this connection uses. Nil for the local socket.
    public private(set) var address: NetworkAddress?

    private var decoder: LinkDecoder

    private init(descriptor: Int32, welcome: LinkWelcome, decoder: LinkDecoder) {
        self.descriptor = descriptor
        self.welcome = welcome
        self.decoder = decoder
    }

    public var haven: HavenInfo { welcome.haven }

    deinit {
        Descriptor.close(descriptor)
    }

    #if os(macOS)
    // The socket of the daemon of this build: Haven, or Haven Dev for a debug build.
    public static var standardSocket: URL {
        HavenPaths.standard().daemonSocket
    }

    public static func open(socket: URL = standardSocket, hello: LinkHello, timeout: Int32 = 2000) throws -> DaemonConnection {
        try open(route: .local(socket), hello: hello, timeout: timeout)
    }
    #endif

    public static func open(route: HavenRoute, hello: LinkHello, timeout: Int32 = 2000) throws -> DaemonConnection {
        let reached = try route.reach()
        let connection = try greet(reached.descriptor, hello: hello, timeout: timeout)
        connection.address = reached.address
        return connection
    }

    // The first connection of a new device, with what the QR code of Haven holds. Haven answers
    // only after the user confirmed the device at the Mac. So this waits for that time. When the
    // user does not confirm, it throws the reason of Haven. Each later connection uses
    // `DeviceRoute(invitation:key:)` with the same key.
    public static func pair(with invitation: PairingInvitation, key: NoisePrivateKey, name: String, device: DeviceKind, timeout: Int32 = 6 * 60 * 1000) throws -> DaemonConnection {
        try DevicePairing().run(with: invitation, key: key, name: name, device: device, timeout: timeout)
    }

    private static func greet(_ descriptor: Int32, hello: LinkHello, timeout: Int32) throws -> DaemonConnection {
        do {
            return try exchangeGreeting(on: descriptor, hello: hello, timeout: timeout)
        } catch {
            Descriptor.close(descriptor)
            throw error
        }
    }

    // After an error, the socket is still open. The caller closes it.
    fileprivate static func exchangeGreeting(
        on descriptor: Int32,
        hello: LinkHello,
        timeout: Int32,
        beforeTheAnswer: (inout LinkDecoder) throws -> Void = { _ in }
    ) throws -> DaemonConnection {
        try Descriptor.writeAll(descriptor, LinkFrame.encode(.hello(hello)))

        var decoder = LinkDecoder()
        try beforeTheAnswer(&decoder)
        switch try SocketReading.nextMessage(from: descriptor, &decoder, timeout: timeout) {
        case .welcome(let welcome):
            return DaemonConnection(descriptor: descriptor, welcome: welcome, decoder: decoder)
        case .refused(let refusal):
            throw ConnectionError.refused(refusal.reason)
        default:
            throw ConnectionError.closed
        }
    }

    public func send(_ message: LinkMessage) throws {
        try Descriptor.writeAll(descriptor, LinkFrame.encode(message))
    }

    // The messages that arrived together with an earlier message and wait in memory. A caller that
    // waits for the socket with poll must take these first, because poll does not know about them.
    public func takeBufferedMessages() throws -> [LinkMessage] {
        try SocketReading.bufferedMessages(in: &decoder)
    }

    // Reads what the socket has now. Call it when poll says that the socket is readable.
    // Throws when the daemon closed the connection.
    public func receiveAvailable() throws -> [LinkMessage] {
        try SocketReading.availableMessages(from: descriptor, &decoder)
    }

    public func nextMessage(timeout: Int32) throws -> LinkMessage {
        try SocketReading.nextMessage(from: descriptor, &decoder, timeout: timeout)
    }

    // Waits for the first message that `match` accepts. Each other message is dropped. So only a
    // client that does not follow the changes can use this.
    public func waitFor<Value>(timeout: Int32, _ match: (LinkMessage) -> Value?) throws -> Value {
        let clock = ContinuousClock()
        let deadline = clock.now + .milliseconds(timeout)
        while true {
            let left = deadline - clock.now
            guard left > .zero else {
                throw ConnectionError.noAnswer
            }
            let milliseconds = Int32(clamping: left.components.seconds * 1000 + left.components.attoseconds / 1_000_000_000_000_000)
            if let value = match(try nextMessage(timeout: max(1, milliseconds))) {
                return value
            }
        }
    }
}

// The first connection of a new device, which the user of the device can stop. `run` waits on
// one thread until the user confirms the device at the Mac. `cancel` comes from a different thread.
public final class DevicePairing: @unchecked Sendable {
    private let lock = NSLock()
    // The socket of the pairing while `run` waits for the answer of Haven.
    private var descriptor: Int32?
    private var isCancelled = false

    public init() {}

    // Throws `CancellationError` after `cancel`. When Haven answered before the cancel, the
    // device is paired. This then gives the connection.
    //
    // `havenTookTheCode` runs on the thread of the caller when Haven accepted the code. From then
    // on, the user must confirm the device at the Mac. It gets the number that Haven shows too, or
    // nil for a Haven of before that number. Haven sends its value for that number at once, with no answer
    // of the user, so `valueTimeout` is short.
    public func run(
        with invitation: PairingInvitation,
        key: NoisePrivateKey,
        name: String,
        device: DeviceKind,
        timeout: Int32 = 6 * 60 * 1000,
        valueTimeout: Int32 = 10_000,
        havenTookTheCode: (CheckNumber?) -> Void = { _ in }
    ) throws -> DaemonConnection {
        guard let code = invitation.codeBytes else {
            throw DeviceRouteError.invitationNotValid
        }
        guard !wasCancelled else {
            throw CancellationError()
        }
        let reached = try SecurePipe.reach(DeviceRoute(invitation: invitation, key: key), code: code)
        let opened = reached.descriptor
        guard keepUnlessCancelled(opened) else {
            Descriptor.close(opened)
            throw CancellationError()
        }
        let value = invitation.takesCommitment == true ? CheckNumberValue() : nil
        if value == nil {
            havenTookTheCode(invitation.showsCheckNumber == true ? CheckNumber(handshakeHash: reached.handshakeHash) : nil)
        }

        let hello = LinkHello(
            client: .portal,
            name: name,
            device: device,
            showsCheckNumber: true,
            knowsSharing: true,
            checkNumberCommitment: value?.commitment(handshakeHash: reached.handshakeHash)
        )
        let answer = Result {
            try DaemonConnection.exchangeGreeting(on: opened, hello: hello, timeout: timeout) { decoder in
                if let value {
                    havenTookTheCode(try Self.checkNumber(with: value, on: opened, &decoder, handshakeHash: reached.handshakeHash, timeout: valueTimeout))
                }
            }
        }
        let wasCancelled = releaseAndReportCancel()
        switch answer {
        case .success(let connection):
            return connection
        case .failure(let error):
            Descriptor.close(opened)
            throw wasCancelled ? CancellationError() : error
        }
    }

    // The value of this side goes out only after the value of Haven arrived. See `CheckNumberValue`.
    private static func checkNumber(
        with value: CheckNumberValue,
        on descriptor: Int32,
        _ decoder: inout LinkDecoder,
        handshakeHash: [UInt8],
        timeout: Int32
    ) throws -> CheckNumber {
        let message: LinkMessage
        do {
            message = try SocketReading.nextMessage(from: descriptor, &decoder, timeout: timeout)
        } catch ConnectionError.noAnswer {
            // "No answer" tells the user that nobody confirmed the device. Nobody was asked yet.
            throw ConnectionError.closed
        }
        switch message {
        case .checkNumberValueOfHaven(let ofHaven):
            try Descriptor.writeAll(descriptor, LinkFrame.encode(.checkNumberValueOfPortal(value)))
            return CheckNumber(handshakeHash: handshakeHash, ofPortal: value, ofHaven: ofHaven)
        case .refused(let refusal):
            throw ConnectionError.refused(refusal.reason)
        default:
            throw ConnectionError.closed
        }
    }

    // Haven then sees that the device went away. The code of the QR code still works.
    public func cancel() {
        lock.lock()
        defer { lock.unlock() }
        isCancelled = true
        // The thread of `run` closes the socket. A close here could hit a new socket with the
        // same number.
        if let descriptor {
            shutdown(descriptor, SHUT_RDWR)
        }
    }

    private var wasCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isCancelled
    }

    private func keepUnlessCancelled(_ opened: Int32) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !isCancelled else {
            return false
        }
        descriptor = opened
        return true
    }

    private func releaseAndReportCancel() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        descriptor = nil
        return isCancelled
    }
}
