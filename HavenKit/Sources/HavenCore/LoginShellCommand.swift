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

    // The place of the prompt in the line that starts a tool. The line gives it to the tool in a way
    // in which a prompt that starts with "-" is no option.
    package static let promptMark = "{prompt}"
    package static let claudeCodeWithThePrompt = "claude -- \(promptMark)"

    // Nil for a shell for which Haven does not know how it reads a variable.
    package static func makeWithThePrompt(_ line: String, shell: String) -> [String]? {
        switch URL(filePath: shell).lastPathComponent {
        case "zsh", "bash", "sh", "dash", "ksh": make(lineForAPOSIXShell(line), shell: shell)
        case "fish": make(promptForFish + line.replacing(promptMark, with: "$prompt"), shell: shell)
        default: nil
        }
    }

    // For a tool that must never get a typed prompt: a shell that Haven does not know starts sh for the
    // line. Codex and Antigravity CLI first ask if the user trusts the folder. The Enter key after a
    // typed prompt would answer that question. The line has no single quote of its own. It has
    // no "$" either: xonsh puts the value of a variable into a text in single quotes, and sh would then
    // run a part of the prompt.
    package static func makeWithThePromptInEachShell(_ line: String, shell: String) -> [String] {
        makeWithThePrompt(line, shell: shell) ?? make("\(startOfSh)\(lineForAPOSIXShell(line, promptFrom: "`/usr/bin/printenv \(HavenVariable.prompt)`"))'", shell: shell)
    }

    private static let startOfSh = "exec /bin/sh -c '"

    private static func lineForAPOSIXShell(_ line: String, promptFrom source: String = "$\(HavenVariable.prompt)") -> String {
        promptForAPOSIXShell + line.replacing(promptMark, with: "\"\(source)\"")
    }

    // The tool that such a command starts. Nil for a different command.
    package static func tool(of command: [String]) -> String? {
        guard command.count == options.count + 2, Array(command[1...options.count]) == options, var line = command.last else {
            return nil
        }
        for start in [startOfSh, promptForAPOSIXShell, promptForFish] where line.hasPrefix(start) {
            line.removeFirst(start.count)
        }
        return line.split(separator: " ").first.map(String.init)
    }
}
