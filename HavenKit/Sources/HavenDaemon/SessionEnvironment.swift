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
    static let fallbackShell = "/bin/zsh"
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
        var record = passwd()
        var found: UnsafeMutablePointer<passwd>?
        var buffer = [CChar](repeating: 0, count: 4096)
        guard getpwuid_r(getuid(), &record, &buffer, buffer.count, &found) == 0, found != nil, let shell = record.pw_shell else {
            return nil
        }

        let path = String(cString: shell)
        return path.isEmpty ? nil : path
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
    // works too. Haven adds no argument to `claude`. Nil means that the daemon cannot start this
    // program.
    func command(shell: String) -> [String]? {
        switch self {
        case .terminal: []
        case .claudeCode: [shell, "-l", "-i", "-c", "claude"]
        case .other: nil
        }
    }
}
