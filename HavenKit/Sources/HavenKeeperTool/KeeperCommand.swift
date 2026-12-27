import ArgumentParser
import Darwin
import Foundation
import HavenCore
import HavenKeeper
import HavenWire

// The start of the keeper program. The program itself is one line, so an Xcode target and a build
// with `swift build` use the same code.
public enum KeeperTool {
    public static func main() {
        KeeperCommand.main()
    }
}

struct KeeperCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(
            commandName: "haven-keeper",
            abstract: "Keeps one session alive. The command `haven start` runs this program."
        )
    }

    @Option(help: "The id of the session.")
    var id: String

    @Option(help: "A name for the session.")
    var name: String?

    @Option(help: "The folder in which the program starts.")
    var directory: String

    @Option var columns: UInt16 = 80
    @Option var rows: UInt16 = 24
    @Option var cellWidth: UInt16 = 0
    @Option var cellHeight: UInt16 = 0

    @Flag(help: "When the program ends with no error, the session goes on with the login shell.")
    var shellAfterCommand = false

    @Option(help: "The id of the session next to which Haven puts this session.")
    var nextTo: String?

    @Argument(parsing: .postTerminator, help: "The program to run. The default is the login shell.")
    var command: [String] = []

    func run() throws {
        guard let sessionID = SessionID(id) else {
            throw ValidationError("\(id) is not a session id.")
        }
        var neighbor: SessionID?
        if let nextTo {
            guard let neighborID = SessionID(nextTo) else {
                throw ValidationError("\(nextTo) is not a session id.")
            }
            neighbor = neighborID
        }

        let environment = ProcessInfo.processInfo.environment
        let options = KeeperOptions(
            id: sessionID,
            name: name,
            command: command,
            prompt: environment[HavenVariable.prompt],
            workingDirectory: directory,
            size: TerminalSize(columns: columns, rows: rows, cellWidth: cellWidth, cellHeight: cellHeight),
            environment: environment,
            statusDescriptor: environment[HavenVariable.statusDescriptor].flatMap { Int32($0) },
            toolPath: KeeperOptions.tool(nextTo: Bundle.main.executableURL),
            shellAfterTheCommand: shellAfterCommand,
            nextTo: neighbor
        )

        // The keeper must not keep the folder of the user busy. The program gets its own folder.
        chdir("/")

        let code = Keeper(options: options, paths: .standard(environment: environment)).run()
        throw ExitCode(code)
    }
}
