import Foundation
import Testing
@testable import HavenAdapters

struct TerminalCommandTests {
    private static let nexus = "export PATH=\"$HOME/Library/Application Support/Nexus/bin:$PATH\" # Added by Nexus (Settings > General > Add Nexus to PATH)"

    // A home folder of the test, with a program in place of the haven tool.
    private struct Home {
        let folder: TestFolder
        let command: TerminalCommand

        init() throws {
            folder = try TestFolder()
            command = Self.command(in: folder, tool: "Haven Test.app/haven")
            try folder.write("#!/bin/sh\necho \"ran $1\"\n", to: "Haven Test.app/haven", isProgram: true)
        }

        static func command(in folder: TestFolder, tool: String) -> TerminalCommand {
            TerminalCommand(
                name: "haven-test",
                app: "Haven Test",
                tool: folder.file(tool),
                folder: folder.url.appending(path: "Library/Application Support/Haven/bin", directoryHint: .isDirectory),
                home: folder.url
            )
        }

        func run(_ shell: String, _ arguments: [String]) throws -> String {
            let process = Process()
            let output = Pipe()
            process.executableURL = URL(filePath: shell)
            process.arguments = arguments
            process.environment = ["HOME": folder.path, "PATH": "/usr/bin:/bin"]
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            try process.run()
            let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            return text
        }
    }

    // An interactive shell reads .zshrc itself. It also takes the terminal of the tests, and then it
    // hangs. So this shell gets the file.
    @Test func theCommandWorksInAWindowAndInALoginShell() throws {
        let home = try Home()
        defer { home.folder.remove() }

        try home.command.turnOn()

        #expect(home.command.isOn)
        #expect(try home.run("/bin/zsh", ["-c", "source ~/.zshrc; haven-test list"]) == "ran list\n")
        #expect(try home.run("/bin/zsh", ["-l", "-c", "haven-test list"]) == "ran list\n")
    }

    @Test func turningItOffGivesTheFilesBackAsTheyWere() throws {
        let home = try Home()
        defer { home.folder.remove() }
        try home.folder.write("export EDITOR=vim\n\nalias ll='ls -l'\n", to: ".zshrc")
        try home.folder.write("eval something\n", to: ".zprofile")

        try home.command.turnOn()
        try home.command.turnOn()
        #expect(home.folder.text(of: ".zshrc") == "export EDITOR=vim\n\nalias ll='ls -l'\n\(home.command.line)\n")
        try home.command.turnOff()

        #expect(!home.command.isOn)
        #expect(home.folder.text(of: ".zshrc") == "export EDITOR=vim\n\nalias ll='ls -l'\n")
        #expect(home.folder.text(of: ".zprofile") == "eval something\n")
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: home.folder.file("Library/Application Support/Haven/bin/haven-test").path(percentEncoded: false))) == nil)
    }

    @Test func aLastLineWithNoEndStaysALineOfItsOwn() throws {
        let home = try Home()
        defer { home.folder.remove() }
        try home.folder.write("export EDITOR=vim", to: ".zshrc")

        try home.command.turnOn()

        #expect(home.folder.text(of: ".zshrc") == "export EDITOR=vim\n\(home.command.line)\n")
    }

    @Test func theLineOfNexusStaysLast() throws {
        let home = try Home()
        defer { home.folder.remove() }
        try home.folder.write("export EDITOR=vim\n\(Self.nexus)\n", to: ".zshrc")
        try home.folder.write("\(Self.nexus)\nexport LATER=1\n", to: ".zprofile")

        try home.command.turnOn()

        #expect(home.folder.text(of: ".zshrc") == "export EDITOR=vim\n\(home.command.line)\n\(Self.nexus)\n")
        #expect(home.folder.text(of: ".zprofile") == "\(Self.nexus)\nexport LATER=1\n\(home.command.line)\n")
    }

    @Test func aFileThatTheUserProtectedStaysAndTheOtherFileLosesTheLine() throws {
        let home = try Home()
        defer { home.folder.remove() }
        let file = try home.folder.write("export EDITOR=vim\n", to: ".zshrc")
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.path(percentEncoded: false))

        #expect(throws: ShellFileError(file: "~/.zshrc")) { try home.command.turnOn() }

        #expect(!home.command.isOn)
        #expect(home.folder.text(of: ".zshrc") == "export EDITOR=vim\n")
        #expect(home.folder.text(of: ".zprofile") == "")
    }

    @Test func aFileInAFolderOfDotfilesStaysALinkAndKeepsItsPermissions() throws {
        let home = try Home()
        defer { home.folder.remove() }
        let file = try home.folder.write("export EDITOR=vim\n", to: "dotfiles/zshrc")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path(percentEncoded: false))
        let link = home.folder.file(".zshrc").path(percentEncoded: false)
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: "dotfiles/zshrc")

        try home.command.turnOn()

        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link) == "dotfiles/zshrc")
        #expect(home.folder.text(of: "dotfiles/zshrc") == "export EDITOR=vim\n\(home.command.line)\n")
        #expect(try FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false))[.posixPermissions] as? Int == 0o600)
    }

    @Test func anAppThatMovedGetsANewLinkOnlyWhenTheSettingIsOn() throws {
        let home = try Home()
        defer { home.folder.remove() }
        let moved = Home.command(in: home.folder, tool: "Moved/haven")
        let link = home.folder.file("Library/Application Support/Haven/bin/haven-test").path(percentEncoded: false)

        moved.bringUpToDate()
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: link)) == nil)

        try home.command.turnOn()
        moved.bringUpToDate()

        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link) == home.folder.file("Moved/haven").path(percentEncoded: false))
    }

    @Test func aFolderWithSpecialCharactersIsOneWordOfTheLine() {
        let command = TerminalCommand(
            name: "haven-test",
            app: "Haven Test",
            tool: URL(filePath: "/haven"),
            folder: URL(filePath: "/Volumes/My \"Disk\"/$bin/", directoryHint: .isDirectory),
            home: URL(filePath: "/Users/someone", directoryHint: .isDirectory)
        )

        #expect(command.line == "export PATH=\"/Volumes/My \\\"Disk\\\"/\\$bin:$PATH\" # Added by Haven Test (Settings > Advanced > Command line)")
    }
}
