import Testing
@testable import HavenCore

struct LoginShellCommandTests {
    @Test(arguments: ["/bin/zsh", "/bin/bash", "/opt/homebrew/bin/bash", "/bin/sh", "/bin/ksh", "/bin/dash", "/opt/homebrew/bin/fish"])
    func theCommandTellsItsToolAlsoWithAPrompt(shell: String) throws {
        let withAPrompt = try #require(LoginShellCommand.makeWithThePrompt("claude", shell: shell))

        #expect(LoginShellCommand.tool(of: withAPrompt) == "claude")
        #expect(LoginShellCommand.tool(of: LoginShellCommand.make("claude", shell: shell)) == "claude")
        #expect(LoginShellCommand.tool(of: LoginShellCommand.make("claude --resume 'a'", shell: shell)) == "claude")
    }

    @Test func aShellThatHavenDoesNotKnowGetsNoPrompt() {
        #expect(LoginShellCommand.makeWithThePrompt("claude", shell: "/opt/homebrew/bin/nu") == nil)
    }

    @Test(arguments: [[], ["claude"], ["/bin/zsh", "-c", "claude"], ["/bin/zsh", "-l", "-i", "-c", "claude", "more"]])
    func aDifferentCommandGivesNoTool(command: [String]) {
        #expect(LoginShellCommand.tool(of: command) == nil)
    }
}
