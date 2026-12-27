import Foundation

// The command of a session of an AI tool: the login shell of the user, which starts the tool. So the
// tool gets the same environment as in a new terminal window.
package enum LoginShellCommand {
    private static let options = ["-l", "-i", "-c"]
    // The shell reads the prompt from its variable, so no character of the prompt needs a quote. The
    // tool gets the variable with no value. The prompt is no argument of the shell: zsh shows such an
    // argument to the start files of the user, and `shift` in a start file would remove it.
    private static let promptForAPOSIXShell = "\(HavenVariable.prompt)= "
    private static let promptForFish = "set -l prompt $\(HavenVariable.prompt); set -e \(HavenVariable.prompt); "

    package static func make(_ line: String, shell: String) -> [String] {
        [shell] + options + [line]
    }

    // The tool gets the prompt as its argument after "--", so a prompt that starts with "-" is no
    // option. Nil for a shell for which Haven does not know how it reads a variable.
    package static func makeWithThePrompt(_ tool: String, shell: String) -> [String]? {
        switch URL(filePath: shell).lastPathComponent {
        case "zsh", "bash", "sh", "dash", "ksh": make("\(promptForAPOSIXShell)\(tool) -- \"$\(HavenVariable.prompt)\"", shell: shell)
        case "fish": make("\(promptForFish)\(tool) -- $prompt", shell: shell)
        default: nil
        }
    }

    // The tool that such a command starts. Nil for a different command.
    package static func tool(of command: [String]) -> String? {
        guard command.count == options.count + 2, Array(command[1...options.count]) == options, var line = command.last else {
            return nil
        }
        for start in [promptForAPOSIXShell, promptForFish] where line.hasPrefix(start) {
            line.removeFirst(start.count)
        }
        return line.split(separator: " ").first.map(String.init)
    }
}
