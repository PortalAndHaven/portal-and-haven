import Foundation
import HavenCore
import HavenWire
import Synchronization

// The terminal of one session in a window of Portal. The connection goes through the socket of the
// daemon to the keeper of the session.
//
// All work is on one queue. The callbacks come on that queue.
public final class SessionStream: @unchecked Sendable {
    public enum End: Equatable, Sendable {
        // The program ended. The code is the exit code that a shell gives for it.
        case programEnded(code: Int32)
        // The keeper closed this window. The session continues.
        case detached
        case refused(String)
        case connectionLost
    }

    private struct LaterSize {
        var note: SessionSizeNote
        var output: [Data] = []
    }

    // The most bytes that one call of `onOutput` gives. The first output is the screen of the session, and a
    // long one comes in pieces of this size.
    public static let largestOutput = WireFrame.largestOutputPiece

    // The bytes for the engine.
    public var onOutput: @Sendable (Data) -> Void = { _ in }
    // Not after `leave`.
    public var onEnd: @Sendable (End) -> Void = { _ in }
    // The size of the session, from a Haven that tells it. The output after it is drawn for
    // that size. So the stream keeps that output until the view says with `viewShows` that its
    // engine is ready for it. The number names this report in that answer.
    //
    // Set this before the view gives its first size. Without it, the stream asks Haven for no
    // size and the view shows each session as a Haven of before this does.
    public var onSessionSize: (@Sendable (SessionSizeNote, Int) -> Void)?

    // The keys that can wait for the connection, in bytes.
    private static let mostWaitingBytes = 64 * 1024
    private static let hereInterval = Duration.milliseconds(500)
    // A Mac with much work can need some seconds for an answer, and a connection can fail one time.
    // The session still runs then, so the stream does not give up at once.
    private static let answerTime: Int32 = 10_000
    private static let mostTriesToOpen = 3
    private static let waitBeforeTheNextTry = DispatchTimeInterval.seconds(1)
    // The limits for the session of a different person. A changed Haven can send any size, and it can send
    // sizes without an end, so that the output only waits.
    static let largestSharedGrid = (columns: UInt16(1000), rows: UInt16(500))
    // The earlier output of a session with many colors can be some times larger than the 10 MB of text that
    // an engine keeps.
    private static let mostKeptBytesOfASharedSession = 64 * 1024 * 1024
    private static let longestReason = 300
    // A window that the user drags gives many sizes. The view must not run behind for long.
    private static let mostLaterSizes = 4
    // A view that does not answer must not keep the output forever. A test sets a different time.
    var longestWaitForTheView = DispatchTimeInterval.seconds(1)

    private let session: SessionID
    private let route: HavenRoute
    // True for the session of a different person, who shares it. Nothing of this window goes to it: no
    // key, no size and no focus. Haven throws these away too.
    private let onlyLooks: Bool
    private let queue = DispatchQueue(label: "haven.session-stream")
    private var connection: KeeperConnection?
    private var readSource: DispatchSourceRead?
    private var splitter = InputSplitter(takesTheDetachKey: false)
    private var pendingFlush: DispatchWorkItem?
    private var isClosed = false
    // True from the call of `leave`, at once on the thread of the caller.
    private let hasLeft = Atomic<Bool>(false)
    // True while the stream has a keeper that knows `clear screen`. The view asks this on its
    // own thread, inside the handling of a key.
    private let keeperClearsTheScreen = Atomic<Bool>(false)
    private var waitingEvents: [InputEvent] = []
    private var waitingBytes = 0
    private var layoutSize: TerminalSize?
    private var engineGrid: (columns: UInt16, rows: UInt16)?
    private var sentSize: TerminalSize?
    private var triesToOpen = 0
    private let clock = ContinuousClock()
    // What the window reported last about the keyboard of its terminal.
    private var hasTheFocus = false
    private var lastTimeHere: ContinuousClock.Instant?
    private var sizeReports = 0
    // The output after the last size report. Nil while output goes to the view at once.
    private var keptOutput: [Data]?
    private var keptBytes = 0
    // The last size report. Haven drew the output after it for this size.
    private var sizeOfTheOutput: SessionSizeNote?
    // The sizes that arrived while the view still worked on the last size report, each with its output.
    // The view gets them one after the other, so it shows each screen at the size of that screen.
    private var laterSizes: [LaterSize] = []
    // The grid that the view shows for the last size report. Nil until the view answered.
    private var gridOfTheView: (columns: UInt16, rows: UInt16)?
    // True after the view got output.
    private var viewHasAScreen = false

    #if os(macOS)
    public convenience init(session: SessionID, socket: URL = DaemonConnection.standardSocket) {
        self.init(session: session, route: .local(socket))
    }
    #endif

    public init(session: SessionID, route: HavenRoute, onlyLooks: Bool = false) {
        self.session = session
        self.route = route
        self.onlyLooks = onlyLooks
    }

    public func layoutChanged(to size: TerminalSize) {
        queue.async { [self] in
            layoutSize = size
            sendTheSizeWhenTheEngineHasIt()
        }
    }

    public func engineChanged(columns: UInt16, rows: UInt16) {
        queue.async { [self] in
            engineGrid = (columns, rows)
            sendTheSizeWhenTheEngineHasIt()
            giveTheKeptOutputWhenTheEngineIsReady()
        }
    }

    // The answer of the view to a size report: the view now has this grid for that size. The
    // engine draws on its own thread and can still have the grid of before.
    public func viewShows(columns: UInt16, rows: UInt16, forSizeReport number: Int) {
        queue.async { [self] in
            guard number == sizeReports, keptOutput != nil else {
                return
            }
            gridOfTheView = (columns, rows)
            giveTheKeptOutputWhenTheEngineIsReady()
        }
    }

    // The bytes that the engine writes: the keys of the user and the answers of the terminal.
    public func typed(_ data: Data) {
        guard !onlyLooks else {
            return
        }
        queue.async { [self] in
            send(withoutTheFocus(splitter.feed(Array(data))))
            scheduleFlush()
        }
    }

    // The terminal of this window got the keyboard or lost it. The window says this itself. The
    // engine reports the focus only while the program asked for it. On the Mac the engine also
    // reports it for a window in the background.
    public func focusChanged(to focused: Bool) {
        queue.async { [self] in
            hasTheFocus = focused
            if focused {
                lastTimeHere = clock.now
            }
            send([.focus(focused)])
        }
    }

    // The user is at this window: it opened, it came to the front or the user touched its
    // terminal. Haven then gives the session the size of this window. Haven has one message for
    // this, the focus. A terminal without the keyboard takes the focus back at once, so the
    // program of the session hears nothing.
    //
    // A scroll calls this many times in a second. One message in each interval is enough.
    public func userIsHere() {
        queue.async { [self] in
            let now = clock.now
            if let lastTimeHere, now < lastTimeHere + Self.hereInterval {
                return
            }
            lastTimeHere = now
            send(hasTheFocus ? [.focus(true)] : [.focus(true), .focus(false)])
        }
    }

    // The user pressed the clear key of the terminal. The engine of a view clears only its own
    // terminal: the keeper of the session keeps the output, and each window that opens later
    // shows it again. So the keeper does the clear, for each window of the session.
    //
    // False when the keeper is of before this request, and while the stream has no connection.
    // The view then lets its engine clear its own terminal, as before.
    public func clearScreen() -> Bool {
        guard !onlyLooks, keeperClearsTheScreen.load(ordering: .sequentiallyConsistent) else {
            return false
        }
        queue.async { [self] in
            guard !isClosed, let connection, connection.clearsTheScreen else {
                return
            }
            attempt { try connection.send(.clearScreen) }
        }
        return true
    }

    // The window closes. The session continues. This does not wait for the queue. The queue can
    // be inside a connect that takes some seconds. The caller can be the main thread.
    public func leave() {
        hasLeft.store(true, ordering: .sequentiallyConsistent)
        queue.async { [self] in
            send([.detach])
            close(reporting: nil)
        }
    }

    // The keeper draws the screen for the size that it gets. The engine must have that size
    // already. Otherwise it reads the screen with the wrong size and shows an empty or broken screen.
    private func sendTheSizeWhenTheEngineHasIt() {
        guard let layoutSize, let engineGrid, layoutSize.isUsable, !isClosed else {
            return
        }
        guard layoutSize.columns == engineGrid.columns, layoutSize.rows == engineGrid.rows else {
            return
        }
        guard layoutSize != sentSize else {
            return
        }
        sentSize = layoutSize

        guard let connection else {
            open(with: layoutSize)
            return
        }
        guard !onlyLooks else {
            return
        }
        attempt { try connection.send(.resize(layoutSize)) }
    }

    private func open(with size: TerminalSize) {
        let hello = Hello(kind: onlyLooks ? .viewer : .terminal, size: onlyLooks ? nil : size, followsTheSize: onSessionSize == nil ? nil : true)
        do {
            use(try KeeperConnection.open(session: session, through: route, hello: hello, timeout: Self.answerTime))
        } catch ConnectionError.refused(let reason) {
            close(reporting: .refused(reason))
        } catch {
            openAgainLater()
        }
    }

    private func openAgainLater() {
        triesToOpen += 1
        guard triesToOpen < Self.mostTriesToOpen, !hasLeft.load(ordering: .sequentiallyConsistent) else {
            close(reporting: .connectionLost)
            return
        }
        // The next try uses the size of that moment.
        sentSize = nil
        queue.asyncAfter(deadline: .now() + Self.waitBeforeTheNextTry) { [self] in
            sendTheSizeWhenTheEngineHasIt()
        }
    }

    private func use(_ opened: KeeperConnection) {
        attempt {
            connection = opened
            keeperClearsTheScreen.store(opened.clearsTheScreen, ordering: .sequentiallyConsistent)
            handle(try opened.takeBufferedMessages())
            guard !isClosed else {
                return
            }

            let source = DispatchSource.makeReadSource(fileDescriptor: opened.descriptor, queue: queue)
            source.setEventHandler { [self] in
                attempt { handle(try opened.receiveAvailable()) }
            }
            source.resume()
            readSource = source

            let early = waitingEvents
            waitingEvents = []
            waitingBytes = 0
            send(early)
        }
    }

    private func handle(_ messages: [WireMessage]) {
        for message in messages {
            switch message {
            case .output(let bytes):
                if keptOutput != nil {
                    if laterSizes.isEmpty {
                        keptOutput?.append(Data(bytes))
                    } else {
                        laterSizes[laterSizes.count - 1].output.append(Data(bytes))
                    }
                    keptBytes += bytes.count
                    if onlyLooks, keptBytes > Self.mostKeptBytesOfASharedSession {
                        close(reporting: .connectionLost)
                    }
                } else if !hasLeft.load(ordering: .sequentiallyConsistent) {
                    // The view of a stream that left is gone.
                    viewHasAScreen = true
                    onOutput(Data(bytes))
                }
            case .sessionSize(let note):
                sizeArrived(onlyLooks ? Self.withinTheLimits(note) : note)
            case .programExit(let exit):
                // The last screen of the program must show, also when the view did not answer yet.
                giveAllOutput()
                close(reporting: .programEnded(code: exit.shellCode))
            case .detached:
                giveAllOutput()
                close(reporting: .detached)
            case .refused(let reason):
                close(reporting: .refused(reason))
            default:
                break
            }
        }
    }

    // A shared session never has the size of this window: Haven does not know that size.
    private static func withinTheLimits(_ note: SessionSizeNote) -> SessionSizeNote {
        var size = note.size
        size.columns = min(size.columns, largestSharedGrid.columns)
        size.rows = min(size.rows, largestSharedGrid.rows)
        return SessionSizeNote(size: size, isOfThisWindow: false)
    }

    private func sizeArrived(_ note: SessionSizeNote) {
        guard onSessionSize != nil else {
            return
        }
        if let last = laterSizes.last {
            if last.output.isEmpty || last.note.size == note.size || laterSizes.count == Self.mostLaterSizes {
                laterSizes[laterSizes.count - 1].note = note
            } else {
                laterSizes.append(LaterSize(note: note))
            }
            return
        }
        if let keptOutput, !keptOutput.isEmpty, let sizeOfTheOutput, sizeOfTheOutput.size != note.size {
            laterSizes.append(LaterSize(note: note))
            return
        }
        keepTheOutput(after: note)
    }

    private func keepTheOutput(after note: SessionSizeNote) {
        guard let onSessionSize else {
            return
        }
        sizeReports += 1
        let number = sizeReports
        if keptOutput == nil {
            keptOutput = []
        }
        sizeOfTheOutput = note
        gridOfTheView = nil
        onSessionSize(note, number)
        queue.asyncAfter(deadline: .now() + longestWaitForTheView) { [self] in
            if number == sizeReports {
                giveTheOutputOrAskAgain()
            }
        }
    }

    private func giveTheKeptOutputWhenTheEngineIsReady() {
        guard let gridOfTheView, let engineGrid, gridOfTheView == engineGrid else {
            return
        }
        giveTheOutputOrAskAgain()
    }

    private func giveTheOutputOrAskAgain() {
        if theWindowHasADifferentSizeNow {
            askForANewScreen()
            return
        }
        giveTheKeptOutput()
        guard !isClosed, !laterSizes.isEmpty else {
            return
        }
        let next = laterSizes.removeFirst()
        keptOutput = next.output
        keepTheOutput(after: next.note)
    }

    // The window changed its size while the screen for its size of before was on its way. A screen for more
    // rows would move its first lines out of the window. The session of a different window keeps the size of
    // that window, so its screen is right.
    private var theWindowHasADifferentSizeNow: Bool {
        guard keptOutput != nil, let sizeOfTheOutput, sizeOfTheOutput.isOfThisWindow, let layoutSize, layoutSize.isUsable, let engineGrid else {
            return false
        }
        // The user is at a different window by now. To open the session again would take it back.
        if let last = laterSizes.last, !last.note.isOfThisWindow {
            return false
        }
        // While the engine is not at the size of the window yet, the next size comes soon.
        guard layoutSize.columns == engineGrid.columns, layoutSize.rows == engineGrid.rows else {
            return false
        }
        return layoutSize.columns != sizeOfTheOutput.size.columns || layoutSize.rows != sizeOfTheOutput.size.rows
    }

    // Haven sends a complete screen only to a window that opens. So the window opens the session again.
    private func askForANewScreen() {
        guard !isClosed, !hasLeft.load(ordering: .sequentiallyConsistent), let earlier = connection else {
            return
        }
        // The keeper can be gone already. The new connection then tells it.
        try? earlier.send(.detach)
        keeperClearsTheScreen.store(false, ordering: .sequentiallyConsistent)
        readSource?.cancel()
        readSource = nil
        connection = nil
        keptOutput = nil
        keptBytes = 0
        laterSizes = []
        sizeOfTheOutput = nil
        gridOfTheView = nil
        sentSize = nil

        // The new screen comes with its history and needs an empty terminal.
        if viewHasAScreen {
            onOutput(Data((TerminalReset.fromAnyScreen + TerminalReset.emptyWindow + "\u{1B}[3J").utf8))
        }
        // Haven must know again that the user is at this window.
        if lastTimeHere != nil {
            send(hasTheFocus ? [.focus(true)] : [.focus(true), .focus(false)])
        }
        sendTheSizeWhenTheEngineHasIt()
    }

    private func giveTheKeptOutput() {
        guard let kept = keptOutput else {
            return
        }
        keptOutput = nil
        keptBytes -= kept.reduce(0) { $0 + $1.count }
        gridOfTheView = nil
        guard !isClosed, !hasLeft.load(ordering: .sequentiallyConsistent) else {
            return
        }
        viewHasAScreen = viewHasAScreen || !kept.isEmpty
        for data in kept {
            onOutput(data)
        }
    }

    private func giveAllOutput() {
        giveTheKeptOutput()
        let later = laterSizes
        laterSizes = []
        for size in later {
            keptOutput = size.output
            giveTheKeptOutput()
        }
    }

    private func withoutTheFocus(_ events: [InputEvent]) -> [InputEvent] {
        events.filter { event in
            if case .focus = event {
                return false
            }
            return true
        }
    }

    private func send(_ events: [InputEvent]) {
        guard !isClosed, !onlyLooks else {
            return
        }
        // The connection opens when the engine has the size of the view. A key that the user
        // types before that waits for it.
        guard let connection else {
            for event in events where waitingBytes < Self.mostWaitingBytes {
                waitingEvents.append(event)
                waitingBytes += event.byteCount
            }
            return
        }
        // The two messages of `userIsHere` must reach the keeper together.
        let messages: [WireMessage] = events.map { event in
            switch event {
            case .input(let bytes): .input(bytes)
            case .reply(let bytes): .reply(bytes)
            case .focus(let focused): .focus(focused)
            case .detach: .detach
            }
        }
        attempt { try connection.send(messages) }
    }

    // A key such as Escape alone can be the start of a longer sequence. The splitter waits a moment
    // for the rest before it sends the key.
    private func scheduleFlush() {
        pendingFlush?.cancel()
        pendingFlush = nil
        guard let wait = splitter.pendingWait else {
            return
        }

        let flush = DispatchWorkItem { [self] in
            send(withoutTheFocus(splitter.flush()))
        }
        pendingFlush = flush
        queue.asyncAfter(deadline: .now() + .milliseconds(Int(wait)), execute: flush)
    }

    private func attempt(_ work: () throws -> Void) {
        do {
            try work()
        } catch ConnectionError.refused(let reason) {
            close(reporting: .refused(reason))
        } catch {
            close(reporting: .connectionLost)
        }
    }

    private func close(reporting end: End?) {
        guard !isClosed else {
            return
        }
        isClosed = true
        keeperClearsTheScreen.store(false, ordering: .sequentiallyConsistent)
        pendingFlush?.cancel()
        readSource?.cancel()
        readSource = nil
        connection = nil
        waitingEvents = []
        keptOutput = nil
        laterSizes = []

        // The engine and this stream hold each other through these callbacks. Without this, both
        // stay in memory after the window closed.
        let report = onEnd
        onOutput = { _ in }
        onEnd = { _ in }
        onSessionSize = nil
        if let end, !hasLeft.load(ordering: .sequentiallyConsistent) {
            guard case .refused(let reason) = end else {
                report(end)
                return
            }
            report(.refused(onlyLooks ? ReasonForAPerson.shown(reason) : PlainText.name(reason, longest: Self.longestReason)))
        }
    }
}

private extension InputEvent {
    var byteCount: Int {
        switch self {
        case .input(let bytes), .reply(let bytes): bytes.count
        case .focus, .detach: 1
        }
    }
}
