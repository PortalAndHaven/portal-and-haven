import Testing
@testable import HavenCore

struct LoginShellCommandTests {
    @Test(arguments: ["/bin/zsh", "/bin/bash", "/opt/homebrew/bin/bash", "/bin/sh", "/bin/ksh", "/bin/dash", "/opt/homebrew/bin/fish"])
    func theCommandTellsItsToolAlsoWithAPrompt(shell: String) throws {
        let withAPrompt = try #require(LoginShellCommand.makeWithThePrompt("claude -- {prompt}", shell: shell))

        #expect(LoginShellCommand.tool(of: withAPrompt) == "claude")
        #expect(LoginShellCommand.tool(of: LoginShellCommand.make("claude", shell: shell)) == "claude")
        #expect(LoginShellCommand.tool(of: LoginShellCommand.make("claude --resume 'a'", shell: shell)) == "claude")
    }

    @Test func thePromptTakesThePlaceOfItsMark() {
        #expect(LoginShellCommand.makeWithThePrompt("agy --prompt-interactive={prompt}", shell: "/bin/zsh")?.last == "HAVEN_PROMPT= agy --prompt-interactive=\"$HAVEN_PROMPT\"")
        #expect(LoginShellCommand.makeWithThePrompt("codex -- {prompt}", shell: "/opt/homebrew/bin/fish")?.last == "set -l prompt $HAVEN_PROMPT; set -e HAVEN_PROMPT; codex -- $prompt")
    }

    @Test func aShellThatHavenDoesNotKnowGetsNoPrompt() {
        #expect(LoginShellCommand.makeWithThePrompt("claude -- {prompt}", shell: "/opt/homebrew/bin/nu") == nil)
    }

    @Test func aShellThatHavenDoesNotKnowStartsShForAToolThatNeverGetsATypedPrompt() {
        let command = LoginShellCommand.makeWithThePromptInEachShell("codex -- {prompt}", shell: "/opt/homebrew/bin/nu")

        #expect(command == ["/opt/homebrew/bin/nu", "-l", "-i", "-c", "exec /bin/sh -c 'HAVEN_PROMPT= codex -- \"`/usr/bin/printenv HAVEN_PROMPT`\"'"])
        #expect(LoginShellCommand.tool(of: command) == "codex")
        #expect(LoginShellCommand.makeWithThePromptInEachShell("codex -- {prompt}", shell: "/bin/zsh") == LoginShellCommand.makeWithThePrompt("codex -- {prompt}", shell: "/bin/zsh"))
    }

    @Test(arguments: [[], ["claude"], ["/bin/zsh", "-c", "claude"], ["/bin/zsh", "-l", "-i", "-c", "claude", "more"]])
    func aDifferentCommandGivesNoTool(command: [String]) {
        #expect(LoginShellCommand.tool(of: command) == nil)
    }
}
