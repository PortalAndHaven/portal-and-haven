import ArgumentParser
import Foundation
import HavenClient
import HavenCore
import HavenWire

struct StartCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(
            commandName: "start",
            abstract: "Start a session and open it.",
            discussion: """
            Examples:
              haven start                      Start your shell.
              haven start claude               Start Claude Code.
              haven start --name ticket-12 -- claude --continue
              haven start --detached --next-to ticket-12 -- claude

            Inside a session, the new session goes next to that session, even without --next-to.
            """
        )
    }

    @Option(name: .shortAndLong, help: "A name for the session. You can use it in place of the id.")
    var name: String?

    @Option(name: .shortAndLong, help: "The folder in which the program starts. The default is the current folder.")
    var directory: String?

    @Flag(name: .long, help: "Start the session and do not open it.")
    var detached = false

    @Option(
        name: .long,
        help: ArgumentHelp(
            "The id or the name of a running session. The new session goes directly after it in Portal, in the same project and group.",
            valueName: "session"
        )
    )
    var nextTo: String?

    @Argument(parsing: .captureForPassthrough, help: "The program to run. The default is your shell.")
    var command: [String] = []

    func run() throws {
        try Report.errors {
            let environment = ProcessInfo.processInfo.environment
            let paths = HavenPaths.standard(environment: environment)
            try paths.prepare()

            if !detached, let current = environment[HavenVariable.session] {
                throw CommandFailure("This terminal is inside the session \(current). Add --detached, or detach first with Ctrl+\\.")
            }
            try checkName(paths)
            let neighbor = try neighbor(paths, environment)

            let terminal = LocalTerminal()
            guard detached || terminal.isTerminal else {
                throw CommandFailure("A session needs a terminal. Run this command in a terminal window, or add --detached.")
            }

            let id = SessionID.random()
            let request = LaunchRequest(
                id: id,
                name: name,
                command: command.first == "--" ? Array(command.dropFirst()) : command,
                workingDirectory: try workingDirectory(),
                size: terminal.isTerminal ? terminal.size() : .fallback,
                environment: environment,
                nextTo: neighbor
            )
            try KeeperLauncher.launch(request, paths: paths)

            if detached {
                print("Started the session \(name.map { "\($0) (\(id.rawValue))" } ?? id.rawValue).")
                return
            }
            try Attaching.attach(to: id, paths: paths, environment: environment)
        }
    }

    private func checkName(_ paths: HavenPaths) throws {
        guard let name else {
            return
        }
        guard SessionName.isValid(name) else {
            throw CommandFailure("The name \(name) is not valid. Use letters, digits, '-', '_' and '.', with a maximum of \(SessionName.maximumLength) characters.")
        }
        if SessionDirectory(paths: paths).sessions().contains(where: { $0.name == name }) {
            throw CommandFailure("A session with the name \(name) exists already. Open it with `haven attach \(name)`.")
        }
    }

    // The session next to which Haven puts the new session. Without the option it is the session
    // of this terminal. The tool does not check that one: Haven uses the folder of the new session
    // when it does not know the session, for example a session of a different Haven.
    private func neighbor(_ paths: HavenPaths, _ environment: [String: String]) throws -> SessionID? {
        guard let nextTo else {
            return environment[HavenVariable.session].flatMap { SessionID($0) }
        }
        do {
            return try SessionDirectory(paths: paths).find(nextTo).id
        } catch SessionLookupError.notFound {
            throw CommandFailure("No session with the id or the name \(nextTo) is running, so nothing was started. Run `haven list` to see the sessions.")
        }
    }

    private func workingDirectory() throws -> String {
        let current = FileManager.default.currentDirectoryPath
        guard let directory else {
            return current
        }

        let path = URL(filePath: directory, relativeTo: URL(filePath: current, directoryHint: .isDirectory)).standardizedFileURL.path(percentEncoded: false)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw CommandFailure("The folder \(directory) does not exist.")
        }
        return path
    }
}
