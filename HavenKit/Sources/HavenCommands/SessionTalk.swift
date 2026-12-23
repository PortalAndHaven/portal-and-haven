import Foundation
import HavenClient
import HavenCore
import HavenScreen
import HavenWire

// Reads one session and types in it, through the keeper of the session.
//
// A keeper stays through an update of Haven. So a session can have a keeper of before the messages
// for this. The tool is then a window of that session for a moment. It takes the size that the
// session has, so nothing changes for the program and for the other windows.
final class SessionTalk: @unchecked Sendable {
    private static let answerTime: Int32 = 10_000
    // A program can read its keyboard slowly. The keeper stops after a minute, and it types for
    // one client at a time.
    private static let typingTime: Int32 = 150_000
    private static let timeBetweenKeys: useconds_t = 100_000
    private static let timeAfterAText: useconds_t = 250_000

    private let session: SessionID
    private let route: HavenRoute
    // Each use of the connection is on this queue.
    private let queue = DispatchQueue(label: "haven.tool.session")
    private var opened: KeeperConnection?
    // A test uses each keeper as one of an older version.
    private let actsAsAWindow: Bool

    init(_ session: SessionID, through route: HavenRoute, actsAsAWindow: Bool = false) {
        self.session = session
        self.route = route
        self.actsAsAWindow = actsAsAWindow
    }

    convenience init(_ session: SessionID, of link: ToolLink) {
        self.init(session, through: link.route)
    }

    private func knowsTheMessages(_ keeper: KeeperConnection) -> Bool {
        keeper.givesTextAndTypes && !actsAsAWindow
    }

    func text(lines: Int) async throws -> SessionText {
        try await work { talk in
            let control = try talk.control()
            guard talk.knowsTheMessages(control) else {
                return try talk.withAWindow { $0.text(lines: lines) }
            }
            try control.send(.textRequest(TextRequest(lines: lines)))
            guard case .sessionText(let text) = try talk.answer(of: control, timeout: Self.answerTime) else {
                throw ConnectionError.closed
            }
            return text
        }
    }

    // Returns when the program read it all. An empty typing returns when the start text of the
    // session is typed.
    func type(_ typing: Typing) async throws {
        try await work { talk in
            let control = try talk.control()
            guard talk.knowsTheMessages(control) else {
                try talk.withAWindow { try $0.type(typing) }
                return
            }
            try control.send(.typing(typing))
            guard case .typed = try talk.answer(of: control, timeout: Self.typingTime) else {
                throw ConnectionError.closed
            }
        }
    }

    // True while a command of a terminal runs. Nil when the keeper cannot tell it.
    func commandRuns() async throws -> Bool? {
        try await work { talk in
            let control = try talk.control()
            guard talk.knowsTheMessages(control) else {
                return nil
            }
            try control.send(.textRequest(TextRequest(lines: 0)))
            guard case .sessionText(let text) = try talk.answer(of: control, timeout: Self.answerTime) else {
                throw ConnectionError.closed
            }
            return text.commandRuns
        }
    }

    private func work<Value: Sendable>(_ work: @escaping @Sendable (SessionTalk) throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                continuation.resume(with: Result {
                    do {
                        return try work(self)
                    } catch ConnectionError.closed {
                        opened = nil
                        throw CommandFailure("The session ended.")
                    } catch {
                        opened = nil
                        throw error
                    }
                })
            }
        }
    }

    private func control() throws -> KeeperConnection {
        if let opened {
            return opened
        }
        let connection = try KeeperConnection.open(session: session, through: route, hello: Hello(kind: .control), timeout: Self.answerTime)
        opened = connection
        return connection
    }

    private func answer(of connection: KeeperConnection, timeout: Int32) throws -> WireMessage {
        switch try connection.nextMessage(timeout: timeout) {
        case .refused(let reason): throw ConnectionError.refused(reason)
        case .programExit: throw ConnectionError.closed
        case let message: return message
        }
    }

    // MARK: - A keeper of an older version

    private func withAWindow<Value>(_ work: (Window) throws -> Value) throws -> Value {
        // The size can be a different one than at the start of the connection.
        opened = nil
        return try work(try Window(session: session, route: route, size: try control().session.size))
    }

    // A window of the session that no user sees. It has no focus, so the program hears nothing of it.
    private struct Window {
        private static let screenTime = 2.0

        let connection: KeeperConnection
        let screen: ScreenCopy

        init(session: SessionID, route: HavenRoute, size: TerminalSize) throws {
            connection = try KeeperConnection.open(session: session, through: route, hello: Hello(kind: .terminal, size: size), then: [.focus(false)], timeout: SessionTalk.answerTime)
            screen = try ScreenCopy(columns: size.columns, rows: size.rows)
            screen.resize(columns: size.columns, rows: size.rows, cellWidth: size.cellWidth, cellHeight: size.cellHeight)

            // The keeper sends the screen when the program is between two sequences.
            let deadline = Date.now.addingTimeInterval(Self.screenTime)
            while try !readUntilTheKeeperAnswers(), Date.now < deadline {
                usleep(20_000)
            }
        }

        // True when output arrived before the answer.
        @discardableResult
        func readUntilTheKeeperAnswers() throws -> Bool {
            try connection.send(.infoRequest)
            var gotOutput = false
            while true {
                switch try connection.nextMessage(timeout: SessionTalk.answerTime) {
                case .output(let bytes):
                    gotOutput = true
                    screen.write(bytes)
                    // While this window is the only one, the keeper leaves the questions of the
                    // program for its terminal to this window.
                    let replies = screen.takeReplies()
                    if !replies.isEmpty {
                        try connection.send(.reply(replies))
                    }
                case .info:
                    return gotOutput
                case .programExit:
                    throw ConnectionError.closed
                default:
                    continue
                }
            }
        }

        func text(lines: Int) -> SessionText {
            let last = screen.lastLines(min(lines, TextRequest.mostLines))
            return SessionText(text: last.text, hasEarlierLines: last.hasEarlierLines, isOnlyTheWindow: screen.isAlternateScreen)
        }

        func type(_ typing: Typing) throws {
            let text = TypedText.withoutKeys(Array((typing.text ?? "").utf8))
            guard text.count <= TypedText.longest, typing.keys.count <= Typing.mostKeys else {
                throw CommandFailure("This is too much to type in one go.")
            }
            if !text.isEmpty {
                try connection.send(.input(screen.bytes(forTyping: text)))
                usleep(SessionTalk.timeAfterAText)
            }
            for key in typing.keys {
                // The key before can change what the program asks of its terminal.
                try readUntilTheKeeperAnswers()
                try connection.send(.input(screen.bytes(for: key)))
                usleep(SessionTalk.timeBetweenKeys)
            }
            // The answer shows that the keeper read the last key before this connection closes.
            try readUntilTheKeeperAnswers()
        }
    }
}
