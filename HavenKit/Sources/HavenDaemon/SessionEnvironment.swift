import Darwin
import Foundation
import HavenCore
import HavenLink

// What a program gets in a session that the daemon starts. A daemon has almost no environment.
// So the session keeps only the variables that a new terminal window also has, and it names the
// terminal. The login shell of the user adds the rest.
enum SessionEnvironment {
    static let terminalProgram = "ghostty"
    static let terminalVersion = "1.3.2"
    static let fallbackShell = UserShell.fallback
    static let fallbackLanguage = "en_US.UTF-8"

    // HAVEN_KEEPER stays, because a test gives the place of the keeper with it.
    private static let keptVariables = ["HOME", "USER", "LOGNAME", "SHELL", "PATH", "TMPDIR", "SSH_AUTH_SOCK", "LANG", HavenVariable.keeper]

    static func make(
        from daemon: [String: String],
        terminfoFolder: String?,
        shellOfTheUser: @autoclosure () -> String? = SessionEnvironment.shellOfTheUser()
    ) -> [String: String] {
        var result = daemon.filter { keptVariables.contains($0.key) || $0.key.hasPrefix("LC_") }

        if (result["SHELL"] ?? "").isEmpty {
            result["SHELL"] = shellOfTheUser() ?? fallbackShell
        }
        if (result["LANG"] ?? "").isEmpty {
            result["LANG"] = fallbackLanguage
        }

        result["TERM_PROGRAM"] = terminalProgram
        result["TERM_PROGRAM_VERSION"] = terminalVersion
        result["COLORTERM"] = "truecolor"

        guard let terminfoFolder else {
            result["TERM"] = "xterm-256color"
            return result
        }
        result["TERM"] = "xterm-ghostty"
        result["TERMINFO"] = terminfoFolder
        return result
    }

    static func shellOfTheUser() -> String? {
        UserShell.path()
    }

    // Haven brings the terminfo files of Ghostty in its app, because Ghostty is not on each Mac.
    // The daemon is in the folder Helpers of the app and the files are in the folder Resources.
    // Nil means that this build has no such files. macOS looks for an entry in a folder with the
    // code of its first letter. Other systems use the letter itself.
    static func terminfoFolder(forExecutable executable: URL?) -> String? {
        guard let executable else {
            return nil
        }

        let folder = executable
            .resolvingSymlinksInPath()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "Resources/terminfo", directoryHint: .notDirectory)
        let hasEntry = ["78/xterm-ghostty", "x/xterm-ghostty"].contains { entry in
            FileManager.default.fileExists(atPath: folder.appending(path: entry, directoryHint: .notDirectory).path(percentEncoded: false))
        }
        return hasEntry ? folder.path(percentEncoded: false) : nil
    }
}

extension SessionProgram {
    // The program of a session that a different launcher started, such as the haven tool.
    init(ofCommand command: [String]) {
        guard let first = command.first else {
            self = .terminal
            return
        }
        self = URL(filePath: first).lastPathComponent == "claude" ? .claudeCode : .other
    }

    // The command for the keeper. An empty command gives the login shell of the user. Claude Code
    // starts through that shell too, so it gets the same environment as in a new terminal window.
    // The shell reads `claude` as the user types it. So an alias or a function with that name
    // works too. That shell ends with Claude Code. The keeper then starts a new login shell when
    // Claude Code ended with no error, so the session keeps a terminal. Nil means that the daemon
    // cannot start this program. An AI tool of an adapter starts with the command of its adapter.
    func command(shell: String) -> [String]? {
        switch self {
        case .terminal: []
        case .claudeCode: LoginShellCommand.make("claude", shell: shell)
        case .other: nil
        }
    }

    // The same command for a start with a prompt. Claude Code gets no typed text and no Enter key
    // then. So the prompt can never answer a question that Claude Code asks first, such as the
    // question about a new folder. Nil when Haven does not know this shell.
    func commandWithAPrompt(shell: String) -> [String]? {
        self == .claudeCode ? LoginShellCommand.makeWithThePrompt(LoginShellCommand.claudeCodeWithThePrompt, shell: shell) : nil
    }

    // The prompt as an argument. `claude` also has commands, such as `claude update`, and it runs one
    // when the argument is exactly its name, also after "--". A space at the end makes one word a
    // prompt. Claude Code and the tools of the adapters ignore that space.
    //
    // Codex runs a prompt that starts with "!" as a command of the shell, and it asks nothing first.
    // The prompt can come from a ticket that somebody else wrote. A space before it makes it a prompt.
    // The check looks at the first scalar, as Codex does: "!" with an accent is one character in Swift.
    static func argument(forPrompt prompt: String) -> String {
        guard prompt.unicodeScalars.first != "!" else {
            return " \(prompt)"
        }
        return prompt.contains(where: \.isWhitespace) ? prompt : "\(prompt) "
    }
}
