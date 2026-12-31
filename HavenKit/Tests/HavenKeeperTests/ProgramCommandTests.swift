import Foundation
import Testing
@testable import HavenCore
@testable import HavenKeeper
@testable import HavenWire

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

struct KeeperToolTests {
    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "haven-tool-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.resolvingSymlinksInPath()
    }

    private func makeFile(_ file: URL, permissions: Int) throws {
        try Data("#!/bin/sh\n".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: file.path(percentEncoded: false))
    }

    @Test func theToolIsTheProgramInTheFolderOfTheKeeper() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tool = folder.appending(path: "haven", directoryHint: .notDirectory)
        try makeFile(tool, permissions: 0o755)

        let found = KeeperOptions.tool(nextTo: folder.appending(path: "haven-keeper", directoryHint: .notDirectory))

        #expect(found == tool.path(percentEncoded: false))
    }

    @Test func aFolderWithTheNameOfTheToolIsNoTool() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder.appending(path: "haven", directoryHint: .isDirectory), withIntermediateDirectories: true)

        let found = KeeperOptions.tool(nextTo: folder.appending(path: "haven-keeper", directoryHint: .notDirectory))

        #expect(found == nil)
    }

    @Test func aFileThatCannotRunIsNoTool() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try makeFile(folder.appending(path: "haven", directoryHint: .notDirectory), permissions: 0o644)

        let found = KeeperOptions.tool(nextTo: folder.appending(path: "haven-keeper", directoryHint: .notDirectory))

        #expect(found == nil)
    }

    @Test func aKeeperWithoutAToolGivesTheProgramNoToolOfADifferentHaven() {
        let options = KeeperOptions(
            id: .random(),
            command: [],
            workingDirectory: "/",
            size: TerminalSize(columns: 80, rows: 24),
            environment: [HavenVariable.tool: "/the/tool/of/a/different/haven", "PATH": "/bin"]
        )

        #expect(options.programEnvironment[HavenVariable.tool] == nil)
        #expect(options.programEnvironment["PATH"] == "/bin")
        #expect(options.programEnvironment[HavenVariable.session] == options.id.rawValue)
    }

    @Test func aSessionFromAConversationInTheBackgroundIsNoPartOfThatConversation() {
        let options = KeeperOptions(
            id: .random(),
            command: ["claude"],
            workingDirectory: "/",
            size: TerminalSize(columns: 80, rows: 24),
            environment: [HavenVariable.jobOfClaudeCode: "/Users/someone/.claude/jobs/1ebb2a39", "PATH": "/bin"]
        )

        #expect(CallingSession(options.programEnvironment) == .session(options.id))
        #expect(CallingSession(options.commandEnvironment) == .session(options.id))
    }
}
