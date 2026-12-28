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
    // The position in the outbox where the last clear of the output ends.
    private var endOfClear = 0
    // True when the output of the session was cleared and this client did not get the bytes of
    // that clear. A fresh screen draws only the window again, so the terminal of this client
    // still has the cleared output in its history.
    private var missedClear = false

    // No two clients of a keeper have the same number, also not after the end of one of them.
    let number: Int
    // Why this program may not use the session. It gets the reason as the answer to its `hello`,
    // because a client that did not write its `hello` yet can lose the reason.
    let refusal: String?

    init(descriptor: Int32, number: Int = 0, refusal: String? = nil) {
        self.descriptor = descriptor
        self.number = number
        self.refusal = refusal
    }

    // True for the window of a different person, who can only look. It has the stages of a window, and
    // it is no terminal of the user: nothing that it sends counts.
    var isViewer: Bool { viewerOutput != nil }

    private var viewerOutput: ViewerOutput?
    // True for a viewer that also gets the lines above the screen.
    private(set) var getsEarlierOutput = false

    func becomeAViewer(withEarlierOutput getsEarlierOutput: Bool) {
        viewerOutput = ViewerOutput()
        followsTheSize = true
        self.getsEarlierOutput = getsEarlierOutput
    }

    var isTerminal: Bool {
        guard !isViewer else {
            return false
        }
        return switch stage {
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

    // `unfinished` is the start of the sequence that the program did not finish yet. Nil when nobody knows
    // that start: the rest of the sequence then does not pass.
    func sendScreen(toAViewer screen: [UInt8], _ unfinished: [UInt8]?) {
        var ofTheScreen = ViewerOutput()
        var live = ViewerOutput(startsInASequence: unfinished == nil)
        sendScreen(ofTheScreen.pass(screen) + live.pass(unfinished ?? []))
        viewerOutput = live
    }

    // `frame` is the message with `bytes`, which is the same for each window of the user.
    func sendLiveOutput(_ frame: [UInt8], _ bytes: UnsafeRawBufferPointer) {
        guard let passed = viewerOutput?.pass(bytes) else {
            outbox.append(frame)
            return
        }
        guard !passed.isEmpty else {
            return
        }
        outbox.append(WireFrame.encode(.output(passed)))
    }

    // The bytes of live output that wait for this client, without a screen that is still on its way.
    var waitingOutputBytes: Int {
        outbox.appendedBytes - max(outbox.writtenBytes, endOfScreen)
    }

    func dropWaitingOutput() {
        outbox.keepOnlyStartedFrame()
        endOfScreen = min(endOfScreen, outbox.appendedBytes)
        if endOfClear > outbox.appendedBytes {
            missedClear = true
            endOfClear = 0
        }
    }

    // The bytes that clear the output, as one output message for a client that shows the session.
    func sendClear(_ frame: [UInt8]) {
        outbox.append(frame)
        endOfClear = outbox.appendedBytes
    }

    // For a client that waits for a fresh screen at the moment of a clear.
    func missesAClear() {
        missedClear = true
    }

    // True one time after a clear that this client did not get. Its next screen must then erase
    // the history of its terminal too.
    func takeMissedClear() -> Bool {
        defer { missedClear = false }
        return missedClear
    }

    func close() {
        guard !isClosed else {
            return
        }
        isClosed = true
        Descriptor.close(descriptor)
    }
}
