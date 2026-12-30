import Foundation
import HavenCore
import JavaScriptCore
import Testing
@testable import HavenAdapters

// OpenCode has no command that removes an MCP server. So Haven adds one file to its folder of plugins, and
// removes only that file. The terminal tells the states.
struct OpenCodeExtensionTests {
    // An OpenCode for the tests. It keeps each command, and its background program runs when the file
    // `runs` exists.
    private static let tool = """
    #!/bin/sh
    printf '%s\\n' "$*" >>"$TOOL_HOME/commands"
    case "$*" in
    --version) cat "$TOOL_HOME/version" ;;
    "service status") if [ -e "$TOOL_HOME/runs" ]; then echo http://127.0.0.1:49374; else echo stopped; fi ;;
    esac
    """

    private struct OpenCode {
        let folder: TestFolder
        let adapters: Adapters
        let adapter: Adapter
        private let shell: String
        private let environment: [String: String]

        // `shell` is the text of a program that takes the place of zsh.
        init(version: String = "opencode v2.7.0", shell: String? = nil, variables: (TestFolder) -> [String: String] = { _ in [:] }) throws {
            let folder = try TestFolder()
            self.folder = folder
            self.shell = try shell.map { try folder.write($0, to: "shells/zsh", isProgram: true).path(percentEncoded: false) } ?? "/bin/sh"
            environment = [
                "PATH": "\(folder.path)bin:/usr/bin:/bin",
                "HOME": try folder.folder("my home").path(percentEncoded: false),
                "TOOL_HOME": folder.path,
            ].merging(variables(folder)) { $1 }
            adapters = Self.adapters(in: folder, shell: self.shell, environment: environment)
            adapter = try Repository.adapter("opencode")
            try folder.write(OpenCodeExtensionTests.tool, to: "bin/opencode", isProgram: true)
            try folder.write("\(version)\n", to: "version")
        }

        // The same Haven after the user changed these variables in a start file.
        func withVariables(_ variables: [String: String]) -> Adapters {
            Self.adapters(in: folder, shell: shell, environment: environment.merging(variables) { $1 })
        }

        private static func adapters(in folder: TestFolder, shell: String, environment: [String: String]) -> Adapters {
            Adapters(
                folder: Repository.adapters,
                copies: folder.url.appending(path: "Application Support/Adapters", directoryHint: .isDirectory),
                marks: .test,
                shell: LoginShell(shell: shell, environment: environment)
            )
        }

        func files(in folder: String) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: "\(self.folder.path)\(folder)")) ?? []).sorted()
        }
    }

    private static let plugins = "my home/.config/opencode/plugins"

    @Test func havenAddsAndRemovesOnlyItsOwnFile() async throws {
        let openCode = try OpenCode()
        defer { openCode.folder.remove() }
        try openCode.folder.write("export default {}\n", to: "\(Self.plugins)/mine.js")

        #expect(await openCode.adapters.turnOn(openCode.adapter) == .on)
        #expect(await openCode.adapters.turnOn(openCode.adapter) == .on)
        #expect(openCode.files(in: Self.plugins) == ["haven-test.js", "mine.js"])
        #expect(await openCode.adapters.turnOff(openCode.adapter) == .off)
        #expect(openCode.files(in: Self.plugins) == ["mine.js"])
    }

    @Test func aBackgroundProgramThatRunsReadsTheChange() async throws {
        let openCode = try OpenCode()
        defer { openCode.folder.remove() }

        _ = await openCode.adapters.turnOn(openCode.adapter)
        let withoutABackgroundProgram = openCode.folder.lines(of: "commands").filter { $0 == "reload" }.count
        try openCode.folder.write("", to: "runs")
        _ = await openCode.adapters.turnOff(openCode.adapter)
        _ = await openCode.adapters.turnOn(openCode.adapter)

        #expect(withoutABackgroundProgram == 0)
        #expect(openCode.folder.lines(of: "commands").filter { $0 == "reload" }.count == 2)
    }

    @Test(arguments: [("XDG_CONFIG_HOME", "opencode/plugins"), ("OPENCODE_CONFIG_DIR", "plugins")])
    func aConfigFolderOfTheUserGetsTheFile(variable: String, place: String) async throws {
        let openCode = try OpenCode { [variable: "\($0.path)my config"] }
        defer { openCode.folder.remove() }

        #expect(await openCode.adapters.turnOn(openCode.adapter) == .on)
        #expect(openCode.files(in: "my config/\(place)") == ["haven-test.js"])
        #expect(await openCode.adapters.turnOff(openCode.adapter) == .off)
        #expect(openCode.files(in: "my config/\(place)").isEmpty)
        #expect(openCode.files(in: Self.plugins).isEmpty)
    }

    // OpenCode 1 does not start anymore with a plugin of this form.
    @Test(arguments: ["1.19.6", "0.15.0", ""])
    func openCode1GetsNoFile(version: String) async throws {
        let openCode = try OpenCode(version: version)
        defer { openCode.folder.remove() }

        #expect(await openCode.adapters.turnOn(openCode.adapter) == .off)
        #expect(openCode.files(in: Self.plugins).isEmpty)
    }

    @Test(arguments: ["opencode v2.7.0", "2.5.1", "opencode v10.0.0"])
    func aNewerOpenCodeGetsTheFile(version: String) async throws {
        let openCode = try OpenCode(version: version)
        defer { openCode.folder.remove() }

        #expect(await openCode.adapters.turnOn(openCode.adapter) == .on)
    }

    @Test func thePluginStartsTheToolOfItsHavenWithNoSession() async throws {
        let openCode = try OpenCode()
        defer { openCode.folder.remove() }

        _ = await openCode.adapters.turnOn(openCode.adapter)
        let plugin = openCode.folder.text(of: "\(Self.plugins)/haven-test.js")

        #expect(plugin.contains("servers.set(\"haven-test\", {"))
        #expect(plugin.contains("command: [\"\(ExtensionMarks.test.tool.path(percentEncoded: false))\", \"mcp\"]"))
        #expect(plugin.contains("environment: { HAVEN_SESSION: \"\" }"))
        #expect(!plugin.contains("{{"))
    }

    // OpenCode takes the last rule that fits. So the rules of Haven come after its standard rule and before
    // those of the user. Tested with 2.5.1 and 2.7.0.
    @Test func openCodeAsksBeforeHavenChangesSomething() async throws {
        let openCode = try OpenCode()
        defer { openCode.folder.remove() }
        _ = await openCode.adapters.turnOn(openCode.adapter)
        let plugin = openCode.folder.text(of: "\(Self.plugins)/haven-test.js").replacingOccurrences(of: "export default", with: "const plugin =")
        let context = try #require(JSContext())

        context.evaluateScript(plugin)
        context.evaluateScript("""
        const agent = { id: "build", permissions: [{ action: "*", effect: "allow" }, { action: "shell", effect: "ask" }, { action: "*", effect: "deny" }] }
        const agents = { list: () => [agent], update: (id, change) => change(agent) }
        plugin.setup({ mcp: { transform: async () => {} }, agent: { transform: async (change) => change(agents) } })
        """)
        let rules = context.evaluateScript("agent.permissions.map((rule) => `${rule.action} ${rule.effect}`).join(', ')")?.toString()

        #expect(context.exception == nil)
        #expect(rules == "* allow, haven-test_* ask, haven-test_list_* allow, haven-test_read_session allow, haven-test_wait_for_session allow, shell ask, * deny")
    }

    @Test(arguments: ["// A plugin of the user\nexport default {}\n", ""])
    func aFileOfTheUserWithTheSameNameStays(text: String) async throws {
        let openCode = try OpenCode()
        defer { openCode.folder.remove() }
        try openCode.folder.write(text, to: "\(Self.plugins)/haven-test.js")

        #expect(await openCode.adapters.turnOn(openCode.adapter) == .off)
        #expect(await openCode.adapters.turnOff(openCode.adapter) == .off)
        #expect(openCode.folder.text(of: "\(Self.plugins)/haven-test.js") == text)
        #expect(openCode.files(in: Self.plugins) == ["haven-test.js"])
    }

    @Test func aLinkInThePlaceOfTheFileIsNotFollowed() async throws {
        let openCode = try OpenCode()
        defer { openCode.folder.remove() }
        _ = await openCode.adapters.turnOn(openCode.adapter)
        let file = openCode.folder.file("\(Self.plugins)/haven-test.js")
        let other = try openCode.folder.write("// Haven added this file\nmine\n", to: "other.js")
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: other)

        #expect(await openCode.adapters.turnOn(openCode.adapter) == .on)
        #expect(openCode.folder.text(of: "other.js") == "// Haven added this file\nmine\n")
        #expect(openCode.folder.text(of: "\(Self.plugins)/haven-test.js").contains("servers.set"))
    }

    @Test(arguments: [true, false])
    func aSettingsFolderThatChangedKeepsNoFileOfHaven(turnsOnAgain: Bool) async throws {
        let openCode = try OpenCode()
        defer { openCode.folder.remove() }
        _ = await openCode.adapters.turnOn(openCode.adapter)
        let moved = openCode.withVariables(["OPENCODE_CONFIG_DIR": "\(openCode.folder.path)other config"])

        #expect(await moved.state(of: openCode.adapter) == .off)
        if turnsOnAgain {
            #expect(await moved.turnOn(openCode.adapter) == .on)
            #expect(openCode.files(in: "other config/plugins") == ["haven-test.js"])
            #expect(openCode.files(in: Self.plugins).isEmpty)
        }
        #expect(await moved.turnOff(openCode.adapter) == .off)
        #expect(openCode.files(in: "other config/plugins").isEmpty)
        #expect(openCode.files(in: Self.plugins).isEmpty)
    }

    @Test func aNewVersionReachesOpenCodeAlsoWithAnAliasOfTheUser() async throws {
        let shell = "#!/bin/zsh\nunsetopt errexit\nalias cp='cp -i' rm='rm -i' mv='mv -i' grep='grep -v'\neval \"$4\"\n"
        let openCode = try OpenCode(shell: shell)
        defer { openCode.folder.remove() }
        #expect(await openCode.adapters.turnOn(openCode.adapter) == .on)
        try openCode.folder.write("", to: "runs")
        try openCode.folder.write("// Haven added this file\nold\n", to: "\(Self.plugins)/haven-test.js")
        try openCode.folder.write("old\n", to: "Application Support/Adapters/opencode/plugin.js")

        await openCode.adapters.bringCopiesUpToDate()

        #expect(openCode.folder.text(of: "\(Self.plugins)/haven-test.js").contains("servers.set"))
        #expect(openCode.folder.lines(of: "commands").filter { $0 == "reload" }.count == 1)
        #expect(await openCode.adapters.turnOff(openCode.adapter) == .off)
    }

    @Test func openCodeStartsWithItsPromptAndOpensNoOldConversation() throws {
        let definition = try Repository.adapter("opencode").definition

        #expect(definition.program == "opencode")
        #expect(definition.startWithAPrompt == "opencode --prompt={prompt}")
        #expect(definition.continueCommand(forConversation: "ses_d3dbaaae6ffe") == nil)
    }

    // OpenCode 2.5.1 and 2.7.0 run a command of the repository in the first prompt. Such a command can run
    // the text after it in a shell, and OpenCode asks nothing first.
    @Test(arguments: [
        ("/issue 1 !`touch file`", "\u{200B}/issue 1 !`touch file`"),
        (" /issue 1", " \u{200B}/issue 1"),
        ("read /etc/hosts", "read /etc/hosts"),
    ])
    func aCommandOfTheRepositoryInThePromptIsPlainText(prompt: String, plain: String) throws {
        let definition = try Repository.adapter("opencode").definition

        #expect(definition.promptWithoutSlashCommands(prompt) == plain)
    }
}
