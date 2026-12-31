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
    // The haven tool of the Haven of this keeper. Nil when the keeper finds no such tool.
    package var toolPath: String?
    // True for a session that keeps a terminal after its program. When the program of the command
    // ends with no error, the login shell of the user takes its place, and the session goes on
    // as a session with no command. Haven asks for this for a session of an AI tool.
    package var shellAfterTheCommand: Bool
    // The session next to which the haven tool started this session. The keeper only tells it
    // in the data of the session. Haven gives the session its place.
    package var nextTo: SessionID?

    package init(
        id: SessionID,
        name: String? = nil,
        command: [String],
        workingDirectory: String,
        size: TerminalSize,
        environment: [String: String],
        scrollbackBytes: Int = ScreenCopy.defaultScrollbackBytes,
        statusDescriptor: Int32? = nil,
        toolPath: String? = nil,
        shellAfterTheCommand: Bool = false,
        nextTo: SessionID? = nil
    ) {
        self.id = id
        self.name = name
        self.command = command
        self.workingDirectory = workingDirectory
        self.size = size
        self.environment = environment
        self.scrollbackBytes = scrollbackBytes
        self.statusDescriptor = statusDescriptor
        self.toolPath = toolPath
        self.shellAfterTheCommand = shellAfterTheCommand
        self.nextTo = nextTo
    }

    // Only the command of the session gets the prompt of the user. The shell of a session with no
    // command, and the shell after the command, get `programEnvironment`.
    var commandEnvironment: [String: String] {
        var result = programEnvironment
        result[HavenVariable.prompt] = command.isEmpty ? nil : environment[HavenVariable.prompt]
        return result
    }

    // The program gets the environment of the terminal that started the session. So it sees the
    // same terminal as in a direct start. HAVEN_SESSION tells a tool that it runs inside a session.
    // HAVEN_TOOL never keeps the value of that terminal, which can be the tool of a different Haven.
    // A conversation of Claude Code in the background can start a session. That session is no part
    // of the conversation, so it does not get the folder of its job.
    var programEnvironment: [String: String] {
        var result = environment
        result[HavenVariable.jobOfClaudeCode] = nil
        result[HavenVariable.statusDescriptor] = nil
        result[HavenVariable.prompt] = nil
        result[HavenVariable.session] = id.rawValue
        result[HavenVariable.tool] = toolPath
        return result
    }

    // The haven tool is in the folder of the keeper, in the app and in a build folder.
    package static func tool(nextTo keeper: URL?) -> String? {
        guard let keeper else {
            return nil
        }

        let path = keeper
            .resolvingSymlinksInPath()
            .deletingLastPathComponent()
            .appending(path: "haven", directoryHint: .notDirectory)
            .path(percentEncoded: false)
        // A folder with the name of the tool also passes the check of `access`.
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), !isFolder.boolValue else {
            return nil
        }
        return access(path, X_OK) == 0 ? path : nil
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
    case havenDoesNotRun

    package var description: String {
        switch self {
        case .havenDoesNotRun: "Haven isn't running. Open Haven and try again."
        case .commandNotFound(let command): "The command \(command) wasn't found."
        case .cannotStartProgram(let command, let code): "The program \(command) didn't start: \(String(cString: strerror(code)))."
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
