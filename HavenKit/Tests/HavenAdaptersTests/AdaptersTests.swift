import Foundation
import Testing
@testable import HavenAdapters

struct AdaptersTests {
    // A tool for the tests. It keeps the name and the folder of each extension in a file.
    private static let tool = """
    #!/bin/sh
    list="$TOOL_HOME/extensions"
    printf '%s\\n' "$*" >>"$TOOL_HOME/commands"
    case $1 in
    add) printf '%s %s\\n' "$2" "$3" >>"$list" ;;
    has) grep -q "^$2 " "$list" 2>/dev/null ;;
    remove) grep -v "^$2 " "$list" >"$list.new"; mv "$list.new" "$list" ;;
    esac
    """

    private static let definition = """
    {
      "id": "test-tool",
      "name": "Test Tool",
      "program": "testtool",
      "check": "testtool has {haven}",
      "install": "testtool add {haven} {extension}",
      "remove": "testtool remove {haven}"
    }
    """

    // The folders of one test: the adapters of an app, the support folder of Haven with a space in
    // its name, and the home of a tool.
    private struct Haven {
        let folder: TestFolder
        let adapters: Adapters

        init(withTheTool: Bool = true, shell: String? = nil) throws {
            let folder = try TestFolder()
            self.folder = folder
            let shell = try shell.map { try folder.write($0, to: "bin/shell", isProgram: true).path(percentEncoded: false) }
            try folder.write(AdaptersTests.definition, to: "app/Adapters/test-tool/adapter.json")
            try folder.write("name={{haven}}\n", to: "app/Adapters/test-tool/extension/.hidden/manifest")
            try folder.write("echo {{haven}}\n", to: "app/Adapters/test-tool/extension/run.sh")
            if withTheTool {
                try folder.write(AdaptersTests.tool, to: "bin/testtool", isProgram: true)
            }
            adapters = Adapters(
                folder: folder.url.appending(path: "app/Adapters", directoryHint: .isDirectory),
                copies: folder.url.appending(path: "Application Support/Adapters", directoryHint: .isDirectory),
                marks: .test,
                shell: LoginShell(shell: shell ?? "/bin/sh", environment: [
                    "PATH": "\(folder.path)bin:/usr/bin:/bin",
                    "HOME": try folder.folder("home").path(percentEncoded: false),
                    "TOOL_HOME": folder.path,
                ])
            )
        }

        var adapter: Adapter { adapters.all[0] }
        var copy: String { "Application Support/Adapters/test-tool" }
    }

    @Test func theAdaptersOfTheRepositoryHaveADefinitionThatHavenCanRead() throws {
        let adapters = Adapter.all(in: Repository.adapters)

        #expect(adapters.map(\.id) == ["claude-code"])
        #expect(adapters.map(\.name) == ["Claude Code"])
    }

    @Test func theAdapterForClaudeCodeOpensAConversationWithItsId() throws {
        let definition = try Repository.adapter("claude-code").definition

        #expect(definition.program == "claude")
        #expect(definition.continueCommand(forConversation: "0b9f6a0c-1d2e-4f3a-8b7c-9d0e1f2a3b4c") == "claude --resume '0b9f6a0c-1d2e-4f3a-8b7c-9d0e1f2a3b4c'")
    }

    @Test func anAdapterWithoutAContinueCommandOpensNoConversation() throws {
        let folder = try TestFolder()
        defer { folder.remove() }
        try folder.write(Self.definition, to: "Adapters/test-tool/adapter.json")

        let adapter = try #require(Adapter.all(in: folder.url.appending(path: "Adapters", directoryHint: .isDirectory)).first)

        #expect(adapter.definition.continueCommand(forConversation: "conversation-1") == nil)
    }

    @Test(arguments: ["", "-c", "--resume", "one two", "a;b", "a'b", "$(id)", "a\nb", ".hidden", "é"])
    func anIdThatAToolCanReadAsSomethingElseOpensNoConversation(id: String) {
        let definition = AdapterDefinition(id: "test-tool", name: "Test Tool", program: "testtool", check: "true", install: "true", remove: "true", continueCommand: "testtool open {conversation}")

        #expect(definition.continueCommand(forConversation: id) == nil)
    }

    @Test func anIdWithLettersDigitsAndThreeMarksOpensAConversation() {
        let definition = AdapterDefinition(id: "test-tool", name: "Test Tool", program: "testtool", check: "true", install: "true", remove: "true", continueCommand: "testtool open {conversation} --fast")

        #expect(definition.continueCommand(forConversation: "Chat_2026-12.13") == "testtool open 'Chat_2026-12.13' --fast")
    }

    @Test func aFolderWithoutADefinitionIsNoAdapter() throws {
        let folder = try TestFolder()
        defer { folder.remove() }
        try folder.write("{}", to: "Adapters/empty/adapter.json")
        try folder.write("no json", to: "Adapters/broken/adapter.json")
        try folder.write("text", to: "Adapters/without/extension/file")
        try folder.write(Self.definition.replacingOccurrences(of: "test-tool", with: "../outside"), to: "Adapters/bad-id/adapter.json")

        #expect(Adapter.all(in: folder.url.appending(path: "Adapters", directoryHint: .isDirectory)).isEmpty)
    }

    @Test func aToolThatTheShellDoesNotKnowIsNotFound() async throws {
        let haven = try Haven(withTheTool: false)
        defer { haven.folder.remove() }

        #expect(await haven.adapters.state(of: haven.adapter) == .toolNotFound)
    }

    @Test func aToolWithoutTheExtensionIsOff() async throws {
        let haven = try Haven()
        defer { haven.folder.remove() }

        #expect(await haven.adapters.state(of: haven.adapter) == .off)
        #expect(haven.folder.lines(of: "commands") == ["has haven-test"])
    }

    @Test func aShellThatCannotRunTheCheckGivesNoAnswerAboutTheTool() async throws {
        let haven = try Haven(shell: "#!/bin/sh\necho 'Unknown option'\nexit 1\n")
        defer { haven.folder.remove() }

        #expect(await haven.adapters.state(of: haven.adapter) == .unknown)
    }

    @Test func aToolKeepsItsCopyWhenTheCheckAfterTheRemovalGivesNoAnswer() async throws {
        let haven = try Haven()
        defer { haven.folder.remove() }
        _ = await haven.adapters.turnOn(haven.adapter)
        try haven.folder.write("#!/bin/sh\ncase $1 in\nhas) sleep 30 ;;\nesac\n", to: "bin/testtool", isProgram: true)
        let slow = Adapters(
            folder: haven.folder.url.appending(path: "app/Adapters", directoryHint: .isDirectory),
            copies: haven.folder.url.appending(path: "Application Support/Adapters", directoryHint: .isDirectory),
            marks: .test,
            shell: LoginShell(shell: "/bin/sh", environment: ["PATH": "\(haven.folder.path)bin:/usr/bin:/bin", "TOOL_HOME": haven.folder.path]),
            checkTime: 1
        )

        #expect(await slow.turnOff(haven.adapter) == .unknown)
        #expect(haven.folder.text(of: "\(haven.copy)/run.sh") == "echo haven-test\n")
    }

    @Test func turnOnWritesTheCopyAndRunsTheInstallCommandWithItsFolder() async throws {
        let haven = try Haven()
        defer { haven.folder.remove() }

        let state = await haven.adapters.turnOn(haven.adapter)

        #expect(state == .on)
        #expect(haven.folder.text(of: "\(haven.copy)/.hidden/manifest") == "name=haven-test\n")
        #expect(haven.folder.text(of: "\(haven.copy)/run.sh") == "echo haven-test\n")
        #expect(haven.folder.lines(of: "extensions") == ["haven-test \(haven.folder.path)\(haven.copy)"])
    }

    @Test func thePathOfTheToolStaysTheSameInAJSONFile() throws {
        let path = "/Applications/My \"other\" apps\\Haven Dev.app/Contents/Helpers/haven"
        let marks = ExtensionMarks(haven: "haven-test", tool: URL(filePath: path, directoryHint: .notDirectory))

        let filled = try marks.filled(in: Data("{\"command\": \"{{tool}}\"}".utf8))

        #expect(try JSONDecoder().decode([String: String].self, from: filled) == ["command": path])
    }

    @Test func turnOffRunsTheRemoveCommandAndDeletesTheCopy() async throws {
        let haven = try Haven()
        defer { haven.folder.remove() }
        _ = await haven.adapters.turnOn(haven.adapter)

        let state = await haven.adapters.turnOff(haven.adapter)

        #expect(state == .off)
        #expect(haven.folder.lines(of: "extensions").isEmpty)
        #expect(!FileManager.default.fileExists(atPath: haven.folder.file(haven.copy).path(percentEncoded: false)))
    }

    @Test func theRemovalOfHavenTurnsOffEachToolWithTheExtension() async throws {
        let haven = try Haven()
        defer { haven.folder.remove() }
        _ = await haven.adapters.turnOn(haven.adapter)

        let stayed = await haven.adapters.turnEachOff()

        #expect(stayed.isEmpty)
        #expect(haven.folder.lines(of: "extensions").isEmpty)
        #expect(!FileManager.default.fileExists(atPath: haven.folder.file(haven.copy).path(percentEncoded: false)))
    }

    @Test func theRemovalOfHavenDoesNotStartAToolThatNeverHadTheExtension() async throws {
        let haven = try Haven()
        defer { haven.folder.remove() }

        #expect(await haven.adapters.turnEachOff().isEmpty)
        #expect(haven.folder.lines(of: "commands").isEmpty)
    }

    @Test func theRemovalOfHavenNamesAToolThatKeepsTheExtension() async throws {
        let haven = try Haven()
        defer { haven.folder.remove() }
        _ = await haven.adapters.turnOn(haven.adapter)
        try haven.folder.write("#!/bin/sh\nexit 0\n", to: "bin/testtool", isProgram: true)

        #expect(await haven.adapters.turnEachOff().map(\.name) == ["Test Tool"])
    }

    @Test func aToolThatDoesNotTakeTheExtensionStaysOff() async throws {
        let haven = try Haven()
        defer { haven.folder.remove() }
        try haven.folder.write("#!/bin/sh\nexit 1\n", to: "bin/testtool", isProgram: true)

        #expect(await haven.adapters.turnOn(haven.adapter) == .off)
    }

    @Test func aNewVersionOfTheExtensionGoesIntoACopyThatExists() async throws {
        let haven = try Haven()
        defer { haven.folder.remove() }
        _ = await haven.adapters.turnOn(haven.adapter)
        try haven.folder.write("echo {{haven}} 2\n", to: "app/Adapters/test-tool/extension/run.sh")
        try FileManager.default.removeItem(at: haven.folder.file("app/Adapters/test-tool/extension/.hidden/manifest"))
        try haven.folder.write("new\n", to: "app/Adapters/test-tool/extension/more/file")

        haven.adapters.bringCopiesUpToDate()

        #expect(haven.folder.text(of: "\(haven.copy)/run.sh") == "echo haven-test 2\n")
        #expect(haven.folder.text(of: "\(haven.copy)/more/file") == "new\n")
        #expect(!FileManager.default.fileExists(atPath: haven.folder.file("\(haven.copy)/.hidden/manifest").path(percentEncoded: false)))
    }

    @Test func aToolWithoutTheExtensionGetsNoCopyAtAnUpdate() throws {
        let haven = try Haven()
        defer { haven.folder.remove() }

        haven.adapters.bringCopiesUpToDate()

        #expect(!FileManager.default.fileExists(atPath: haven.folder.file(haven.copy).path(percentEncoded: false)))
    }

    @Test func aCopyThatIsCurrentStaysAsItIs() async throws {
        let haven = try Haven()
        defer { haven.folder.remove() }
        _ = await haven.adapters.turnOn(haven.adapter)
        let file = haven.folder.file("\(haven.copy)/run.sh").path(percentEncoded: false)
        let written = try FileManager.default.attributesOfItem(atPath: file)[.systemFileNumber] as? Int

        haven.adapters.bringCopiesUpToDate()

        #expect(try FileManager.default.attributesOfItem(atPath: file)[.systemFileNumber] as? Int == written)
    }

    @Test func aPathWithAQuoteIsOneWordOfACommand() {
        #expect(LoginShell.quoted("/Users/o'neil/Application Support") == "'/Users/o'\\''neil/Application Support'")
    }

    @Test func aCommandThatTakesTooLongHasNoStatusAndLeavesNoProgramBehind() async throws {
        let folder = try TestFolder()
        defer { folder.remove() }
        let shell = LoginShell(shell: "/bin/sh", environment: ["PATH": "/usr/bin:/bin"])
        let start = Date.now

        let result = await shell.run("echo started; sleep 30 & echo $! > \(LoginShell.quoted(folder.file("program").path(percentEncoded: false))); wait", timeout: 1)

        #expect(result.status == nil)
        #expect(result.output.contains("started"))
        #expect(Date.now.timeIntervalSince(start) < 10)
        let program = try #require(pid_t(folder.text(of: "program").trimmingCharacters(in: .whitespacesAndNewlines)))
        #expect(kill(program, 0) == -1)
    }

    // A shell that accepts only the command `exec`, as a shell that does not know `||`.
    private static let shellWithADifferentLanguage = "#!/bin/sh\ncase $4 in\n'exec /bin/sh -c '*) eval \"$4\" ;;\n*) exit 2 ;;\nesac\n"

    @Test func aShellWithADifferentLanguageStartsShForTheCommand() async throws {
        let folder = try TestFolder()
        defer { folder.remove() }
        let fish = try folder.write(Self.shellWithADifferentLanguage, to: "fish", isProgram: true)
        let shell = LoginShell(shell: fish.path(percentEncoded: false), environment: ["PATH": "/usr/bin:/bin"])

        let result = await shell.run("false || { echo 'it works'; exit 3; }", timeout: 10)

        #expect(result.status == 3)
        #expect(result.output == "it works\n")
    }

    @Test func aCommandGivesItsStatusAndItsOutput() async {
        let shell = LoginShell(shell: "/bin/sh", environment: ["PATH": "/usr/bin:/bin"])

        let result = await shell.run("echo out; echo error >&2; exit 3", timeout: 10)

        #expect(result.status == 3)
        #expect(result.output.contains("out"))
        #expect(result.output.contains("error"))
    }
}
