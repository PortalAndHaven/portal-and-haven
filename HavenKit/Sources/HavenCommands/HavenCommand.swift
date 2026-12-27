import ArgumentParser
import Foundation
import HavenClient
import HavenCore
import HavenWire

// The start of the haven tool. The program itself is one line, so an Xcode target and a build
// with `swift build` use the same code.
public enum HavenTool {
    public static func main() {
        HavenCommand.main()
    }
}

struct HavenCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(
            commandName: "haven",
            abstract: "Keeps terminal sessions alive. You can leave a session and come back to it.",
            groupedSubcommands: [
                CommandGroup(name: "Sessions", subcommands: [
                    StartCommand.self, AttachCommand.self, ListCommand.self, StatusCommand.self, ReadCommand.self, SendCommand.self,
                    WaitCommand.self, RenameCommand.self, MoveCommand.self, DetachCommand.self, EndCommand.self,
                ]),
                CommandGroup(name: "Projects and templates", subcommands: [
                    ProjectsCommand.self, ProjectCommand.self, GroupCommand.self, TemplatesCommand.self, TemplateCommand.self,
                ]),
                CommandGroup(name: "Haven and Portal", subcommands: [
                    HavensCommand.self, DeviceCommand.self, SettingsCommand.self,
                ]),
                CommandGroup(name: "AI tools", subcommands: [ReportCommand.self, MCPCommand.self]),
            ]
        )
    }
}

// Each command prints with this function and not with the one of Swift, because this one has the same
// name in this module. A name can come from a Haven on a different Mac or from an older Haven, and
// the terminal of the user must not follow a control character in it.
func print(_ text: String) {
    Swift.print(PlainText.forATerminal(text))
}

struct CommandFailure: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}

// The options that each command with a Haven has.
struct HavenOption: ParsableArguments {
    @Option(name: .long, help: ArgumentHelp("The name of a Haven on a different Mac. Portal on this Mac must be open and connected to it. The default is the Haven on this Mac.", valueName: "name"))
    var haven: String?

    func work<Value: Sendable>(_ body: @escaping @Sendable (HavenWork) async throws -> Value) throws -> Value {
        let haven = haven
        return try waitFor { try await HavenWork.on(haven, body) }
    }
}

enum Report {
    // Runs a command and shows an error as one plain line.
    static func errors(of body: () throws -> Void) throws {
        do {
            try body()
        } catch let exit as ExitCode {
            throw exit
        } catch {
            tell(text(of: error))
            throw ExitCode.failure
        }
    }

    static func tell(_ line: String) {
        FileHandle.standardError.write(Data("haven: \(PlainText.forATerminal(line))\n".utf8))
    }

    static func text(of error: any Error) -> String {
        switch error {
        case let still as SessionsStillRun: "\(still.sentence) Add --end-sessions to end \(still.count == 1 ? "it" : "them")."
        case HavenRequestError.failed(let reason): reason
        case HavenRequestError.offline: "The connection to Haven is lost. Try again."
        default: "\(error)"
        }
    }
}

extension SessionInfo {
    var label: String {
        name.map { "\($0) (\(id.rawValue))" } ?? id.rawValue
    }

    // Haven starts an AI tool through the login shell of the user: `<shell> -l -i -c <command>`.
    // The program of such a session is the first word of that command and not the shell.
    var programName: String {
        let startsThroughTheShell = command.count == 5 && command[1...3].elementsEqual(["-l", "-i", "-c"])
        let program = startsThroughTheShell
            ? command[4].split(separator: " ").first.map(String.init)
            : command.first
        return program.map { URL(filePath: $0).lastPathComponent } ?? "shell"
    }
}

extension SessionView {
    var label: String {
        "\(name) (\(id))"
    }
}
