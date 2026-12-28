import Darwin
import Foundation
import HavenTestSupport
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenScreen
@testable import HavenWire

final class TestSession {
    let paths: HavenPaths
    let id: SessionID

    static func makeHome() -> HavenPaths {
        TestHome.make()
    }

    init(
        command: [String] = ["/bin/sh"],
        prompt: String? = nil,
        name: String? = nil,
        size: TerminalSize = TerminalSize(columns: 80, rows: 24),
        environment extra: [String: String] = [:],
        workingDirectory: String = "/tmp",
        shellAfterTheCommand: Bool = false,
        paths: HavenPaths = TestSession.makeHome()
    ) throws {
        self.paths = paths
        id = SessionID.random()
        try paths.prepare()

        var environment = [
            "PATH": "/usr/bin:/bin",
            "TERM": "xterm-256color",
            "PS1": "$ ",
            "HOME": paths.home.path(percentEncoded: false),
            HavenVariable.keeper: TestProducts.keeper,
        ]
        environment.merge(extra) { $1 }

        let request = LaunchRequest(id: id, name: name, command: command, prompt: prompt, workingDirectory: workingDirectory, size: size, environment: environment, shellAfterTheCommand: shellAfterTheCommand)
        try KeeperLauncher.launch(request, paths: paths)
    }

    var socket: URL { paths.socket(for: id) }

    var isRunning: Bool {
        FileManager.default.fileExists(atPath: socket.path(percentEncoded: false))
    }

    var info: SessionInfo? {
        SessionDirectory(paths: paths).sessions().first { $0.id == id }
    }

    func control() throws -> KeeperConnection {
        try KeeperConnection.open(socket: socket, hello: Hello(kind: .control))
    }

    // A test that needs "the window is closed" must wait for the keeper to see it. Other tests of
    // this process start programs with fork, and a new child keeps a copy of each open socket for
    // a moment. So the keeper can see the close a little later than the test did it.
    func waitUntilWindows(_ count: Int, seconds: Double = 10) -> Bool {
        let deadline = Date.now.addingTimeInterval(seconds)
        while info?.terminalClients != count {
            guard Date.now < deadline else {
                return false
            }
            usleep(10000)
        }
        return true
    }

    func waitUntilGone(seconds: Double = 10) -> Bool {
        let deadline = Date.now.addingTimeInterval(seconds)
        while isRunning, Date.now < deadline {
            usleep(20000)
        }
        return !isRunning
    }

    func end() {
        if isRunning, let connection = try? control() {
            try? connection.send(.endProgram)
            _ = waitUntilGone()
        }
        try? FileManager.default.removeItem(at: paths.home)
    }
}

// A client that acts as a terminal window. It draws the output on a screen of its own, as a real
// terminal does. So a test can read what a user would see.
final class TestTerminal {
    let screen: ScreenCopy
    private(set) var programExit: ProgramExit?
    private(set) var wasDetached = false
    private(set) var connectionClosed = false
    private(set) var receivedBytes = 0

    // A test sets this to answer the questions of the program with its own answers.
    var answer: (([UInt8]) -> WireMessage?)?

    // When true, the screen of this client answers the questions of the program, as the Ghostty terminal does.
    var answersAsGhostty = false

    // All answers that this client sent, for a test that checks which questions a program asks.
    private(set) var sentAnswers: [UInt8] = []


    // Each size of the session that the keeper told this window, with the output bytes that
    // this window had at that moment.
    private(set) var sizeNotes: [(note: SessionSizeNote, bytesBefore: Int)] = []

    private var connection: KeeperConnection?

    // A test sets this to read the bytes themselves.
    var keepsTheOutput = false
    private(set) var output: [UInt8] = []

    init(
        _ session: TestSession,
        size: TerminalSize = TerminalSize(columns: 80, rows: 24),
        followsTheSize: Bool = false,
        kind: ClientKind = .terminal,
        includesEarlierOutput: Bool? = nil
    ) throws {
        screen = try ScreenCopy(columns: size.columns, rows: size.rows)
        let hello = Hello(kind: kind, size: size, followsTheSize: followsTheSize ? true : nil, includesEarlierOutput: includesEarlierOutput)
        connection = try KeeperConnection.open(socket: session.socket, hello: hello)
    }

    func type(_ text: String) throws {
        try send(.input(Array(text.utf8)))
    }

    func send(_ message: WireMessage) throws {
        try #require(connection).send(message)
    }

    func sendTogether(_ messages: [WireMessage]) throws {
        try #require(connection).send(messages)
    }

    // The user makes the window larger or smaller: the terminal wraps its lines again and reports the new size.
    func resize(to size: TerminalSize) throws {
        screen.resize(columns: size.columns, rows: size.rows, cellWidth: size.cellWidth, cellHeight: size.cellHeight)
        try send(.resize(size))
    }

    // Closes the connection without a message, as a window that the user closes.
    func disappear() {
        connection = nil
        connectionClosed = true
    }

    @discardableResult
    func wait(seconds: Double = 10, until condition: () -> Bool) -> Bool {
        let deadline = Date.now.addingTimeInterval(seconds)
        while !condition() {
            guard Date.now < deadline else {
                return false
            }
            readMessages(milliseconds: 20)
        }
        return true
    }

    func waitForText(_ text: String, seconds: Double = 10) -> Bool {
        wait(seconds: seconds) { screen.plainText().contains(text) }
    }

    // Reads until no output arrived for the given time. Returns false when the output never stops.
    @discardableResult
    func waitUntilQuiet(for quiet: Double = 1.5, seconds: Double = 30) -> Bool {
        Self.waitUntilQuiet([self], for: quiet, seconds: seconds)
    }

    // Reads all the windows until none of them got output for the given time. A test that compares
    // two windows must use this. A program can change its screen a little later, and then one
    // window has read the change and the other has not.
    @discardableResult
    static func waitUntilQuiet(_ terminals: [TestTerminal], for quiet: Double = 1.5, seconds: Double = 30) -> Bool {
        let deadline = Date.now.addingTimeInterval(seconds)
        var lastCount = terminals.map(\.receivedBytes)
        var lastChange = Date.now
        while Date.now < deadline {
            for terminal in terminals {
                terminal.readMessages(milliseconds: 10)
            }
            let count = terminals.map(\.receivedBytes)
            if count != lastCount {
                lastCount = count
                lastChange = Date.now
            } else if Date.now.timeIntervalSince(lastChange) >= quiet {
                return true
            }
        }
        return false
    }

    func readMessages(milliseconds: Int32) {
        guard let connection, !connectionClosed else {
            usleep(useconds_t(milliseconds) * 1000)
            return
        }
        do {
            let buffered = try connection.takeBufferedMessages()
            guard buffered.isEmpty else {
                buffered.forEach(handle)
                return
            }
            guard Descriptor.waitUntilReadable(connection.descriptor, milliseconds: milliseconds) else {
                return
            }
            try connection.receiveAvailable().forEach(handle)
        } catch {
            connectionClosed = true
        }
    }

    private func handle(_ message: WireMessage) {
        switch message {
        case .output(let bytes):
            receivedBytes += bytes.count
            if keepsTheOutput {
                output += bytes
            }
            screen.write(bytes)
            let ownAnswers = screen.takeReplies()
            if answersAsGhostty, !ownAnswers.isEmpty {
                sentAnswers += ownAnswers
                try? connection?.send(.reply(ownAnswers))
            }
            if let reply = answer?(bytes) {
                try? connection?.send(reply)
            }
        case .programExit(let exit):
            programExit = exit
        case .detached:
            wasDetached = true
        case .sessionSize(let note):
            sizeNotes.append((note, receivedBytes))
        default:
            break
        }
    }
}

// A client that follows the session, as the daemon does. It keeps each message of the keeper.
// So a test can read what a watcher got and in which order.
final class TestWatcher {
    let welcome: SessionInfo
    private(set) var infos: [SessionInfo] = []
    private(set) var programExit: ProgramExit?
    private(set) var outputMessages = 0
    private(set) var connectionClosed = false

    private let connection: KeeperConnection

    init(_ session: TestSession) throws {
        connection = try KeeperConnection.open(socket: session.socket, hello: Hello(kind: .watcher))
        welcome = connection.session
    }

    func send(_ message: WireMessage) throws {
        try connection.send(message)
    }

    @discardableResult
    func wait(seconds: Double = 10, until condition: () -> Bool) -> Bool {
        let deadline = Date.now.addingTimeInterval(seconds)
        while !condition() {
            guard Date.now < deadline else {
                return false
            }
            readMessages(milliseconds: 20)
        }
        return true
    }

    func waitForInfo(seconds: Double = 10, where matches: (SessionInfo) -> Bool) -> Bool {
        wait(seconds: seconds) { infos.contains(where: matches) }
    }

    private func readMessages(milliseconds: Int32) {
        guard !connectionClosed else {
            usleep(useconds_t(milliseconds) * 1000)
            return
        }
        do {
            let buffered = try connection.takeBufferedMessages()
            guard buffered.isEmpty else {
                buffered.forEach(handle)
                return
            }
            guard Descriptor.waitUntilReadable(connection.descriptor, milliseconds: milliseconds) else {
                return
            }
            try connection.receiveAvailable().forEach(handle)
        } catch {
            connectionClosed = true
        }
    }

    private func handle(_ message: WireMessage) {
        switch message {
        case .info(let info):
            infos.append(info)
        case .output:
            outputMessages += 1
        case .programExit(let exit):
            programExit = exit
        default:
            break
        }
    }
}

extension String {
    var hexOfUTF8: String {
        utf8.map { String(format: "%02x", $0) }.joined()
    }
}
