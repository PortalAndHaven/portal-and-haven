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

    // The bytes for the engine.
    public var onOutput: @Sendable (Data) -> Void = { _ in }
    // Not after `leave`.
    public var onEnd: @Sendable (End) -> Void = { _ in }

    // The keys that can wait for the connection, in bytes.
    private static let mostWaitingBytes = 64 * 1024

    private let session: SessionID
    private let route: HavenRoute
    private let queue = DispatchQueue(label: "haven.session-stream")
    private var connection: KeeperConnection?
    private var readSource: DispatchSourceRead?
    private var splitter = InputSplitter()
    private var pendingFlush: DispatchWorkItem?
    private var isClosed = false
    // True from the call of `leave`, at once on the thread of the caller.
    private let hasLeft = Atomic<Bool>(false)
    private var waitingEvents: [InputEvent] = []
    private var waitingBytes = 0
    private var layoutSize: TerminalSize?
    private var engineGrid: (columns: UInt16, rows: UInt16)?
    private var sentSize: TerminalSize?

    #if os(macOS)
    public convenience init(session: SessionID, socket: URL = DaemonConnection.standardSocket) {
        self.init(session: session, route: .local(socket))
    }
    #endif

    public init(session: SessionID, route: HavenRoute) {
        self.session = session
        self.route = route
    }

    // The size of the view after the layout, with the size of a cell.
    public func layoutChanged(to size: TerminalSize) {
        queue.async { [self] in
            layoutSize = size
            sendTheSizeWhenTheEngineHasIt()
        }
    }

    // The size that the terminal of the engine has now.
    public func engineChanged(columns: UInt16, rows: UInt16) {
        queue.async { [self] in
            engineGrid = (columns, rows)
            sendTheSizeWhenTheEngineHasIt()
        }
    }

    // The bytes that the engine writes: the keys of the user and the answers of the terminal.
    public func typed(_ data: Data) {
        queue.async { [self] in
            send(splitter.feed(Array(data)))
            scheduleFlush()
        }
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
        attempt { try connection.send(.resize(layoutSize)) }
    }

    private func open(with size: TerminalSize) {
        attempt {
            let opened = try KeeperConnection.open(session: session, through: route, hello: Hello(kind: .terminal, size: size))
            connection = opened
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
            send(early)
        }
    }

    private func handle(_ messages: [WireMessage]) {
        for message in messages {
            switch message {
            case .output(let bytes):
                // The view of a stream that left is gone.
                if !hasLeft.load(ordering: .sequentiallyConsistent) {
                    onOutput(Data(bytes))
                }
            case .programExit(let exit):
                close(reporting: .programEnded(code: exit.shellCode))
            case .detached:
                close(reporting: .detached)
            case .refused(let reason):
                close(reporting: .refused(reason))
            default:
                break
            }
        }
    }

    private func send(_ events: [InputEvent]) {
        guard !isClosed else {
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
        attempt {
            for event in events {
                switch event {
                case .input(let bytes): try connection.send(.input(bytes))
                case .reply(let bytes): try connection.send(.reply(bytes))
                case .focus(let focused): try connection.send(.focus(focused))
                case .detach: try connection.send(.detach)
                }
            }
        }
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
            send(splitter.flush())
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
        pendingFlush?.cancel()
        readSource?.cancel()
        readSource = nil
        connection = nil
        waitingEvents = []

        // The engine and this stream hold each other through these callbacks. Without this, both
        // stay in memory after the window closed.
        let report = onEnd
        onOutput = { _ in }
        onEnd = { _ in }
        if let end, !hasLeft.load(ordering: .sequentiallyConsistent) {
            report(end)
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
