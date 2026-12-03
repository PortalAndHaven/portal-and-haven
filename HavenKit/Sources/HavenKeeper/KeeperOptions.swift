import Foundation
import HavenCore
import HavenScreen
import HavenWire

package struct KeeperOptions: Sendable {
    package var id: SessionID
    package var name: String?
    // The command as the user gave it. Empty means the login shell of the user.
    package var command: [String]
    package var workingDirectory: String
    package var size: TerminalSize
    package var environment: [String: String]
    package var scrollbackBytes: Int
    // The launcher reads one line from this descriptor: "ready" or the reason of a failed start.
    package var statusDescriptor: Int32?

    package init(
        id: SessionID,
        name: String? = nil,
        command: [String],
        workingDirectory: String,
        size: TerminalSize,
        environment: [String: String],
        scrollbackBytes: Int = ScreenCopy.defaultScrollbackBytes,
        statusDescriptor: Int32? = nil
    ) {
        self.id = id
        self.name = name
        self.command = command
        self.workingDirectory = workingDirectory
        self.size = size
        self.environment = environment
        self.scrollbackBytes = scrollbackBytes
        self.statusDescriptor = statusDescriptor
    }

    // The program gets the environment of the terminal that started the session. So it sees the
    // same terminal as in a direct start. HAVEN_SESSION tells a tool that it runs inside a session.
    var programEnvironment: [String: String] {
        var result = environment
        result[HavenVariable.statusDescriptor] = nil
        result[HavenVariable.session] = id.rawValue
        return result
    }

    // The answer to "which terminal are you?" when no client is connected: the terminal that started the session.
    var terminalVersion: String? {
        guard let program = environment["TERM_PROGRAM"], let version = environment["TERM_PROGRAM_VERSION"] else {
            return nil
        }
        return "\(program) \(version)"
    }
}

package enum KeeperError: Error, Equatable, CustomStringConvertible {
    case commandNotFound(String)
    case cannotStartProgram(String, Int32)

    package var description: String {
        switch self {
        case .commandNotFound(let command): "The command \(command) is not found."
        case .cannotStartProgram(let command, let code): "The program \(command) did not start: \(String(cString: strerror(code)))."
        }
    }
}

package struct ProgramCommand: Equatable, Sendable {
    package var executable: String
    package var arguments: [String]

    package static func resolve(_ command: [String], environment: [String: String], workingDirectory: String) throws -> ProgramCommand {
        guard let name = command.first else {
            return loginShell(environment: environment)
        }
        guard let executable = ExecutableFinder.find(name, environment: environment, workingDirectory: workingDirectory) else {
            throw KeeperError.commandNotFound(name)
        }
        return ProgramCommand(executable: executable, arguments: command)
    }

    // A dash before the name makes the shell a login shell, as in a new terminal window.
    private static func loginShell(environment: [String: String]) -> ProgramCommand {
        let shell = environment["SHELL"].flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/zsh"
        let name = URL(filePath: shell).lastPathComponent
        return ProgramCommand(executable: shell, arguments: ["-\(name)"])
    }
}
