import HavenCore
import HavenWire

final class KeeperClient {
    enum Stage: Equatable {
        // Connected, and the hello message did not arrive yet.
        case greeting
        // A control client. It gets answers and no output.
        case control
        // A watcher. It gets the data of the session after each change and no output.
        case watcher
        // A new terminal client that waits for its first redraw.
        case awaitingFirstScreen(since: ContinuousClock.Instant)
        // A terminal client whose window no longer shows the session correctly. It missed output, or
        // the session got another size. It gets the screen again when its waiting messages are sent.
        case awaitingFreshScreen(since: ContinuousClock.Instant)
        case live
        // It got its last message. The connection closes when that message is sent.
        case leaving
    }

    let descriptor: Int32
    var decoder = WireDecoder()
    var stage = Stage.greeting
    var size = TerminalSize.fallback
    var isFocused = true
    // True for a window that asked for the size of the session in its `hello`.
    var followsTheSize = false
    var outbox = Outbox()
    var isClosed = false
    // True after the first redraw. From then on, the terminal of the client has the modes of the session.
    var gotScreen = false
    // The data of the session that a watcher got last. The keeper sends it again only after a change.
    var knownSession: SessionInfo?

    // The position in the outbox where the last screen for this client ends. The redraw of a long
    // scrollback is large, and it must not count as "this client is too far behind".
    private var endOfScreen = 0

    init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    var isTerminal: Bool {
        switch stage {
        case .awaitingFirstScreen, .awaitingFreshScreen, .live: true
        case .greeting, .control, .watcher, .leaving: false
        }
    }

    var isLive: Bool { stage == .live }

    var isWatcher: Bool { stage == .watcher }

    func send(_ message: WireMessage) {
        outbox.append(WireFrame.encode(message))
    }

    // A client that asks for the data again and again and does not read gets no more answers. So
    // its answers cannot fill the memory of the keeper.
    func answer(with session: SessionInfo, limit: Int) {
        let frame = WireFrame.encode(.info(session))
        guard waitingOutputBytes + frame.count <= limit else {
            return
        }
        outbox.append(frame)
    }

    // Each `info` message has the complete data of the session. So a watcher that is too far
    // behind gets the newest data in place of the messages that still wait.
    func sendSession(_ session: SessionInfo, limit: Int) {
        let frame = WireFrame.encode(.info(session))
        if waitingOutputBytes + frame.count > limit {
            dropWaitingOutput()
        }
        outbox.append(frame)
        knownSession = session
    }

    func sendScreen(_ bytes: [UInt8]) {
        for frame in WireFrame.encodeOutput(bytes) {
            outbox.append(frame)
        }
        endOfScreen = outbox.appendedBytes
    }

    // The bytes of live output that wait for this client, without a screen that is still on its way.
    var waitingOutputBytes: Int {
        outbox.appendedBytes - max(outbox.writtenBytes, endOfScreen)
    }

    func dropWaitingOutput() {
        outbox.keepOnlyStartedFrame()
        endOfScreen = min(endOfScreen, outbox.appendedBytes)
    }

    func close() {
        guard !isClosed else {
            return
        }
        isClosed = true
        Descriptor.close(descriptor)
    }
}
