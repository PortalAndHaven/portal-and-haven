import Darwin
import Foundation
import HavenCore
import HavenWire

package enum AttachOutcome: Equatable, Sendable {
    case detached
    case programEnded(ProgramExit)
    case connectionLost
}

// Shows one session in the local terminal and sends what the user types to it, until the user
// detaches or the program ends.
package final class AttachSession {
    // The keeper answers a detach with the sequences that put the terminal back. When no answer
    // comes, the tool does not wait longer than this.
    private static let detachWait: Int32 = 1000

    private var terminal: LocalTerminal
    private let connection: KeeperConnection
    private var splitter = InputSplitter()
    private var inputIsOpen = true
    private var detachRequestedAt: ContinuousClock.Instant?
    private let clock = ContinuousClock()

    package var session: SessionInfo { connection.session }

    package init(socket: URL, terminal: LocalTerminal) throws {
        self.terminal = terminal
        connection = try KeeperConnection.open(socket: socket, hello: Hello(kind: .terminal, size: terminal.size()))
    }

    // A session of a Haven on a different Mac.
    package init(session: SessionID, through route: HavenRoute, terminal: LocalTerminal) throws {
        self.terminal = terminal
        connection = try KeeperConnection.open(session: session, through: route, hello: Hello(kind: .terminal, size: terminal.size()))
    }

    package func run() throws -> AttachOutcome {
        let signalPipe = try Signals.pipe()
        try Signals.watch(SIGWINCH)
        try Signals.watch(SIGTERM)
        try Signals.watch(SIGHUP)

        try terminal.enterRawMode()
        defer { terminal.restore() }

        let typed = makeWindowEmpty()

        do {
            return try loop(signalPipe: signalPipe, typedBefore: typed)
        } catch is ConnectionError {
            return .connectionLost
        } catch is SystemError {
            return .connectionLost
        }
    }

    // The redraw of the session needs an empty window. The lines that the window shows now go to
    // the scrollback of the terminal, so the user does not lose them. Only the lines above the
    // cursor go there. Without the position of the cursor the whole window goes, and that leaves
    // empty lines in the scrollback. Returns what the user typed in the meantime.
    private func makeWindowEmpty() -> [UInt8] {
        let rows = terminal.size().rows
        let (report, typed) = terminal.askCursorPosition()

        let usedLines = report.map { $0.column > 1 ? $0.row : $0.row - 1 } ?? Int(rows)
        terminal.write(TerminalReset.moveLinesToScrollback(usedLines, rows: rows))
        return typed
    }

    private func loop(signalPipe: Int32, typedBefore: [UInt8]) throws -> AttachOutcome {
        var inputBuffer = [UInt8](repeating: 0, count: 16 * 1024)

        if let outcome = try handle(connection.takeBufferedMessages()) {
            return outcome
        }
        // The user started this command in this window. So the session takes the size of it.
        try connection.send(.focus(true))
        try send(splitter.feed(typedBefore))

        while true {
            var entries = [
                pollfd(fd: connection.descriptor, events: Int16(POLLIN), revents: 0),
                pollfd(fd: signalPipe, events: Int16(POLLIN), revents: 0),
                pollfd(fd: inputIsOpen ? terminal.input : -1, events: Int16(POLLIN), revents: 0),
            ]
            let ready = poll(&entries, nfds_t(entries.count), nextTimeout())
            if ready < 0 {
                guard errno == EINTR else {
                    throw SystemError("poll")
                }
                continue
            }

            if entries[1].revents != 0 {
                try handleSignals(on: signalPipe)
            }
            if entries[0].revents != 0, let outcome = try handle(connection.receiveAvailable()) {
                return outcome
            }
            if entries[2].revents != 0 {
                try readInput(into: &inputBuffer)
            }
            if ready == 0 {
                try send(splitter.flush())
            }
            if let detachRequestedAt, clock.now - detachRequestedAt >= .milliseconds(Int(Self.detachWait)) {
                return .detached
            }
        }
    }

    private func nextTimeout() -> Int32 {
        let waits = [splitter.pendingWait, detachRequestedAt == nil ? nil : Self.detachWait].compactMap { $0 }
        return waits.min() ?? -1
    }

    private func handleSignals(on signalPipe: Int32) throws {
        for signal in Signals.received(on: signalPipe) {
            switch signal {
            case SIGWINCH: try connection.send(.resize(terminal.size()))
            case SIGTERM, SIGHUP: try requestDetach()
            default: break
            }
        }
    }

    private func handle(_ messages: [WireMessage]) -> AttachOutcome? {
        for message in messages {
            switch message {
            case .output(let bytes): terminal.write(bytes)
            case .programExit(let exit): return .programEnded(exit)
            case .detached: return .detached
            case .refused: return .connectionLost
            default: break
            }
        }
        return nil
    }

    private func readInput(into buffer: inout [UInt8]) throws {
        switch Descriptor.read(terminal.input, into: &buffer) {
        case .bytes(let count):
            try send(splitter.feed(Array(buffer[..<count])))
        case .wouldBlock:
            break
        case .closed, .failed:
            inputIsOpen = false
            try requestDetach()
        }
    }

    private func send(_ events: [InputEvent]) throws {
        for event in events {
            guard detachRequestedAt == nil else {
                return
            }
            switch event {
            case .input(let bytes): try connection.send(.input(bytes))
            case .reply(let bytes): try connection.send(.reply(bytes))
            case .focus(let focused): try connection.send(.focus(focused))
            case .detach: try requestDetach()
            }
        }
    }

    private func requestDetach() throws {
        guard detachRequestedAt == nil else {
            return
        }
        detachRequestedAt = clock.now
        try connection.send(.detach)
    }
}
