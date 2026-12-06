import Darwin
import HavenCore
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
        // The control connection, after `hello`.
        case control
        // A session connection, after `open session`. The daemon passes each byte on between the
        // client and this keeper.
        case relay(Endpoint)
    }

    let endpoint: Endpoint
    var decoder = LinkDecoder()
    var stage = Stage.greeting
    var isWatching = false
    var name = "a client"

    init(descriptor: Int32) {
        endpoint = Endpoint(descriptor: descriptor)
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

    func send(_ message: LinkMessage) {
        endpoint.send(LinkFrame.encode(message))
    }
}
