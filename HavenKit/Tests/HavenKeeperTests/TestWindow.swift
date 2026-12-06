import Darwin
import Foundation
import HavenTestSupport
import Testing
@testable import HavenCore
@testable import HavenKeeper
@testable import HavenScreen
@testable import HavenWire

// A terminal window for a test: a pseudo-terminal with a program on it and a screen that draws
// the output. It also answers the questions of the program, as a real terminal does.
final class TestWindow {
    let screen: ScreenCopy

    private let program: ProgramTerminal
    private var buffer = [UInt8](repeating: 0, count: 64 * 1024)
    private var exitStatus: Int32?

    init(_ arguments: [String], environment: [String: String], size: TerminalSize = TerminalSize(columns: 80, rows: 24)) throws {
        screen = try ScreenCopy(columns: size.columns, rows: size.rows)
        let command = try ProgramCommand.resolve(arguments, environment: environment, workingDirectory: "/tmp")
        program = try ProgramTerminal.start(command, environment: environment, workingDirectory: "/tmp", size: size)
    }

    static func environment(home: HavenPaths, extra: [String: String] = [:]) -> [String: String] {
        var environment = [
            "PATH": "/usr/bin:/bin",
            "TERM": "xterm-256color",
            "PS1": "$ ",
            "SHELL": "/bin/sh",
            "HOME": home.home.path(percentEncoded: false),
            HavenVariable.home: home.home.path(percentEncoded: false),
        ]
        environment.merge(extra) { $1 }
        return environment
    }

    var processID: pid_t { program.processID }

    func type(_ text: String) {
        program.queueInput(Array(text.utf8))
    }

    func press(_ bytes: [UInt8]) {
        program.queueInput(bytes)
    }

    func resize(to size: TerminalSize) {
        screen.resize(columns: size.columns, rows: size.rows, cellWidth: 0, cellHeight: 0)
        program.resize(size)
    }

    // The user closes the window: the program on it gets a hangup.
    func close() {
        program.closeMaster()
    }

    func kill() {
        Darwin.kill(program.processID, SIGKILL)
    }

    @discardableResult
    func wait(seconds: Double = 10, until condition: () -> Bool) -> Bool {
        let deadline = Date.now.addingTimeInterval(seconds)
        while !condition() {
            guard Date.now < deadline else {
                return false
            }
            readOutput(milliseconds: 20)
        }
        return true
    }

    func waitForText(_ text: String, seconds: Double = 10) -> Bool {
        wait(seconds: seconds) { screen.plainText().contains(text) }
    }

    // The exit code of the program, as a shell reports it. Nil when the program still runs after the wait.
    func waitForExit(seconds: Double = 10) -> Int32? {
        wait(seconds: seconds) {
            reap()
            return exitStatus != nil
        }
        guard let exitStatus else {
            return nil
        }
        let signal = exitStatus & 0x7F
        return signal == 0 ? (exitStatus >> 8) & 0xFF : 128 + signal
    }

    private func reap() {
        guard exitStatus == nil else {
            return
        }
        var status: Int32 = 0
        if waitpid(program.processID, &status, WNOHANG) == program.processID {
            exitStatus = status
        }
    }

    private func readOutput(milliseconds: Int32) {
        guard program.isOpen, Descriptor.waitUntilReadable(program.descriptor, milliseconds: milliseconds) else {
            usleep(useconds_t(milliseconds) * 1000)
            return
        }
        switch program.read(into: &buffer) {
        case .bytes(let count):
            buffer.withUnsafeBytes { screen.write(UnsafeRawBufferPointer(rebasing: $0[..<count])) }
            program.queueInput(screen.takeReplies())
        case .wouldBlock:
            break
        case .closed, .failed:
            program.closeMaster()
        }
    }
}

enum Tool {
    // Runs `haven` without a terminal and gives its output back.
    static func run(_ arguments: [String], environment: [String: String]) throws -> (output: String, errors: String, code: Int32) {
        let process = Process()
        process.executableURL = URL(filePath: TestProducts.haven)
        process.arguments = arguments
        process.environment = environment
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let outputData = output.fileHandleForReading.readDataToEndOfFile()
        let errorData = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (String(decoding: outputData, as: UTF8.self), String(decoding: errorData, as: UTF8.self), process.terminationStatus)
    }
}
