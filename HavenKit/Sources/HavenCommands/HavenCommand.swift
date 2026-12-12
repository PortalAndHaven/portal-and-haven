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
            subcommands: [StartCommand.self, AttachCommand.self, ListCommand.self, DetachCommand.self, EndCommand.self, ReportCommand.self]
        )
    }
}

struct CommandFailure: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) {
        self.description = description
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
            FileHandle.standardError.write(Data("haven: \(error)\n".utf8))
            throw ExitCode.failure
        }
    }
}

extension SessionInfo {
    var label: String {
        name.map { "\($0) (\(id.rawValue))" } ?? id.rawValue
    }

    var programName: String {
        command.first.map { URL(filePath: $0).lastPathComponent } ?? "shell"
    }
}
