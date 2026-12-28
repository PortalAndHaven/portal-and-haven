// Only a Mac starts a keeper. An iPhone or an iPad cannot start a process.
#if os(macOS)
import Darwin
import Foundation
import HavenCore
import HavenWire

package enum LaunchError: Error, Equatable, CustomStringConvertible {
    case keeperNotFound
    case cannotStartKeeper(Int32)
    case keeperFailed(String)
    case noAnswer

    package var description: String {
        switch self {
        case .keeperNotFound: "The program haven-keeper is not found next to haven or in PATH."
        case .cannotStartKeeper(let code): "The keeper did not start: \(String(cString: strerror(code)))."
        case .keeperFailed(let reason): reason
        case .noAnswer: "The keeper did not report that the session started."
        }
    }
}

package struct LaunchRequest: Sendable {
    package var id: SessionID
    package var name: String?
    package var command: [String]
    // The prompt of the user for an AI tool. The command reads it from its variable, see
    // `LoginShellCommand`. It is no part of `command`, because each client and the file with the state
    // of Haven get that.
    package var prompt: String?
    package var workingDirectory: String
    package var size: TerminalSize
    package var environment: [String: String]
    // True for a session that keeps a terminal after its program: when the program of the
    // command ends with no error, the keeper starts the login shell of the user in its place.
    // Haven asks for this for a session of an AI tool.
    package var shellAfterTheCommand: Bool
    // The session next to which Haven puts the new session. Only the haven tool gives it.
    package var nextTo: SessionID?

    package init(
        id: SessionID,
        name: String?,
        command: [String],
        prompt: String? = nil,
        workingDirectory: String,
        size: TerminalSize,
        environment: [String: String],
        shellAfterTheCommand: Bool = false,
        nextTo: SessionID? = nil
    ) {
        self.id = id
        self.name = name
        self.command = command
        self.prompt = prompt
        self.workingDirectory = workingDirectory
        self.size = size
        self.environment = environment
        self.shellAfterTheCommand = shellAfterTheCommand
        self.nextTo = nextTo
    }
}

package enum KeeperLauncher {
    private static let startWait: Int32 = 10_000

    package static func launch(_ request: LaunchRequest, paths: HavenPaths) throws {
        guard let keeper = keeperExecutable(environment: request.environment) else {
            throw LaunchError.keeperNotFound
        }

        var status: [Int32] = [-1, -1]
        guard pipe(&status) == 0 else {
            throw SystemError("pipe")
        }
        defer { Descriptor.close(status[0]) }

        var environment = request.environment
        environment[HavenVariable.statusDescriptor] = String(status[1])
        environment[HavenVariable.prompt] = request.prompt
        if paths != HavenPaths.standard(environment: request.environment) {
            environment[HavenVariable.home] = paths.home.path(percentEncoded: false)
        }

        let code = spawn(keeper, arguments: [keeper] + arguments(for: request), environment: environment, inherit: status[1])
        Descriptor.close(status[1])
        guard code == 0 else {
            throw LaunchError.cannotStartKeeper(code)
        }

        try waitUntilReady(status[0])
    }

    package static func keeperExecutable(environment: [String: String]) -> String? {
        if let override = HavenVariable.ofATest(HavenVariable.keeper, in: environment) {
            return override
        }
        if let ownPath = Bundle.main.executableURL?.resolvingSymlinksInPath() {
            let sibling = ownPath.deletingLastPathComponent().appending(path: "haven-keeper").path(percentEncoded: false)
            if access(sibling, X_OK) == 0 {
                return sibling
            }
        }
        #if DEBUG
        return ExecutableFinder.find("haven-keeper", environment: environment, workingDirectory: "/")
        #else
        return nil
        #endif
    }

    private static func arguments(for request: LaunchRequest) -> [String] {
        var arguments = [
            "--id", request.id.rawValue,
            "--directory", request.workingDirectory,
            "--columns", String(request.size.columns),
            "--rows", String(request.size.rows),
            "--cell-width", String(request.size.cellWidth),
            "--cell-height", String(request.size.cellHeight),
        ]
        if let name = request.name {
            arguments += ["--name", name]
        }
        if request.shellAfterTheCommand {
            arguments.append("--shell-after-command")
        }
        if let nextTo = request.nextTo {
            arguments += ["--next-to", nextTo.rawValue]
        }
        return arguments + ["--"] + request.command
    }

    // The keeper becomes the leader of a new session. So it has no terminal, and the close of a
    // window or the end of the terminal app does not stop it. It gets no open file of this
    // process, except the pipe for its status.
    private static func spawn(_ path: String, arguments: [String], environment: [String: String], inherit descriptor: Int32) -> Int32 {
        var fileActions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&fileActions)
        defer { posix_spawn_file_actions_destroy(&fileActions) }
        posix_spawn_file_actions_addopen(&fileActions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&fileActions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addopen(&fileActions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addinherit_np(&fileActions, descriptor)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }

        var defaultSignals = sigset_t()
        sigfillset(&defaultSignals)
        sigdelset(&defaultSignals, SIGKILL)
        sigdelset(&defaultSignals, SIGSTOP)
        posix_spawnattr_setsigdefault(&attributes, &defaultSignals)

        var blockedSignals = sigset_t()
        sigemptyset(&blockedSignals)
        posix_spawnattr_setsigmask(&attributes, &blockedSignals)

        let flags = POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK
        posix_spawnattr_setflags(&attributes, Int16(flags))

        let argumentPointers = arguments.map { strdup($0) } + [nil]
        let environmentPointers = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            argumentPointers.forEach { free($0) }
            environmentPointers.forEach { free($0) }
        }

        var processID: pid_t = 0
        return ProcessStarts.withLock {
            posix_spawn(&processID, path, &fileActions, &attributes, argumentPointers, environmentPointers)
        }
    }

    private static func waitUntilReady(_ descriptor: Int32) throws {
        var line: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 1024)

        while !line.contains(UInt8(ascii: "\n")) {
            guard Descriptor.waitUntilReadable(descriptor, milliseconds: startWait) else {
                throw LaunchError.noAnswer
            }
            guard case .bytes(let count) = Descriptor.read(descriptor, into: &buffer) else {
                break
            }
            line += buffer[..<count]
        }

        let text = String(decoding: line, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if text == "ready" {
            return
        }
        throw text.isEmpty ? LaunchError.noAnswer : LaunchError.keeperFailed(text)
    }
}
#endif
