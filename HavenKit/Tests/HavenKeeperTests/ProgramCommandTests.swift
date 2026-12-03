import Testing
@testable import HavenCore
@testable import HavenKeeper

struct ProgramCommandTests {
    @Test func noCommandGivesTheLoginShellOfTheUser() throws {
        let command = try ProgramCommand.resolve([], environment: ["SHELL": "/bin/zsh"], workingDirectory: "/")

        #expect(command == ProgramCommand(executable: "/bin/zsh", arguments: ["-zsh"]))
    }

    @Test func noShellInTheEnvironmentGivesZsh() throws {
        let command = try ProgramCommand.resolve([], environment: [:], workingDirectory: "/")

        #expect(command.executable == "/bin/zsh")
    }

    @Test func aNameIsLookedUpInThePath() throws {
        let command = try ProgramCommand.resolve(["sh", "-c", "true"], environment: ["PATH": "/nowhere:/bin"], workingDirectory: "/")

        #expect(command == ProgramCommand(executable: "/bin/sh", arguments: ["sh", "-c", "true"]))
    }

    @Test func aRelativePathStartsInTheWorkingDirectory() throws {
        let command = try ProgramCommand.resolve(["./sh"], environment: [:], workingDirectory: "/bin")

        #expect(command.executable == "/bin/./sh")
    }

    @Test func anUnknownCommandIsAnError() {
        #expect(throws: KeeperError.commandNotFound("no-such-program")) {
            _ = try ProgramCommand.resolve(["no-such-program"], environment: ["PATH": "/bin"], workingDirectory: "/")
        }
    }

    @Test func aFolderIsNotACommand() {
        #expect(throws: KeeperError.commandNotFound("/bin")) {
            _ = try ProgramCommand.resolve(["/bin"], environment: [:], workingDirectory: "/")
        }
    }
}
