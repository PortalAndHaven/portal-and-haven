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
    has) [ -e "$list" ] && grep -q "^$2 " "$list" ;;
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

        init(withTheTool: Bool = true, shell: String? = nil, update: String? = nil) throws {
            let folder = try TestFolder()
            self.folder = folder
            let shell = try shell.map { try folder.write($0, to: "bin/shell", isProgram: true).path(percentEncoded: false) }
            let definition = AdaptersTests.definition.replacing("\"remove\"", with: update.map { "\"update\": \"\($0)\",\n  \"remove\"" } ?? "\"remove\"")
            try folder.write(definition, to: "app/Adapters/test-tool/adapter.json")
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

        #expect(adapters.map(\.id) == ["claude-code", "codex", "antigravity-cli", "opencode", "grok-build"])
        #expect(adapters.map(\.name) == ["Claude Code", "Codex", "Antigravity CLI", "OpenCode", "Grok Build"])
        #expect(adapters.filter { $0.definition.startWithAPrompt == nil }.map(\.id) == ["claude-code"])
        #expect(adapters.map(\.definition.runsSlashCommands) == [nil, .nowhere, .everywhere, .atTheStart, .atTheStart])
        // `LoginShellCommand` can put the line between single quotes.
        #expect(adapters.compactMap(\.definition.startWithAPrompt).allSatisfy { !$0.contains { "'$`".contains($0) } })
    }

    @Test func theAdapterForClaudeCodeOpensAConversationWithItsId() throws {
        let definition = try Repository.adapter("claude-code").definition

        #expect(definition.program == "claude")
        // Claude Code refuses to resume a conversation that still runs in the background.
        #expect(definition.continueCommand(forConversation: "0b9f6a0c-1d2e") == "claude --resume '0b9f6a0c-1d2e' || claude attach '0b9f6a0c-1d2e'")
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
        #expect(haven.folder.lines(of: "commands").isEmpty)
    }

    @Test func aToolInWhichTheUserRemovedTheExtensionIsOff() async throws {
        let haven = try Haven()
        defer { haven.folder.remove() }
        _ = await haven.adapters.turnOn(haven.adapter)
        try haven.folder.write("", to: "extensions")

        #expect(await haven.adapters.state(of: haven.adapter) == .off)
        #expect(haven.folder.lines(of: "commands").last == "has haven-test")
    }

    @Test func anExtensionOfTheUserWithTheSameNameIsNotTheOneOfHaven() async throws {
        let haven = try Haven()
        defer { haven.folder.remove() }
        try haven.folder.write("haven-test /Users/someone/my-extension\n", to: "extensions")

        #expect(await haven.adapters.state(of: haven.adapter) == .off)
        #expect(await haven.adapters.turnEachOff().isEmpty)
        #expect(haven.folder.lines(of: "extensions") == ["haven-test /Users/someone/my-extension"])
    }

    @Test(arguments: [2, 64, 127])
    func aToolThatCannotListItsExtensionsGivesNoAnswer(status: Int) async throws {
        let haven = try Haven()
        defer { haven.folder.remove() }
        _ = await haven.adapters.turnOn(haven.adapter)
        try haven.folder.write("#!/bin/sh\nexit \(status)\n", to: "bin/testtool", isProgram: true)

        #expect(await haven.adapters.state(of: haven.adapter) == .unknown)
        #expect(await haven.adapters.turnEachOff().map(\.name) == ["Test Tool"])
        #expect(haven.folder.text(of: "\(haven.copy)/run.sh") == "echo haven-test\n")
    }

    // The real check of each adapter, with a tool that gives this list.
    @Test(arguments: ["claude-code", "codex", "antigravity-cli", "grok-build"])
    func theCheckOfAnAdapterReadsTheListOfItsTool(id: String) async throws {
        let folder = try TestFolder()
        defer { folder.remove() }
        let adapter = try Repository.adapter(id)
        let adapters = Adapters(
            folder: Repository.adapters,
            copies: folder.url.appending(path: "copies", directoryHint: .isDirectory),
            marks: .test,
            shell: LoginShell(shell: "/bin/sh", environment: ["PATH": "\(folder.path)bin:/usr/bin:/bin", "HOME": folder.path, "TOOL_HOME": folder.path])
        )
        try folder.write("", to: "copies/\(id)/file")
        try folder.write("#!/bin/sh\ncat \"$TOOL_HOME/list\"\n", to: "bin/\(adapter.definition.program)", isProgram: true)
        func state(withTheList list: String?) async throws -> AdapterState {
            try? FileManager.default.removeItem(at: folder.file("list"))
            if let list {
                try folder.write(list, to: "list")
            }
            return await adapters.state(of: adapter)
        }
        func entry(_ name: String, enabled: Bool) -> String {
            "[\n  {\n    \"id\": \"\(name)@\(name)\",\n    \"pluginId\": \"\(name)@\(name)\",\n    \"name\": \"\(name)\",\n    \"path\": \"/Users/someone/.grok/installed-plugins/grok-build-8f74e22d\",\n    \"enabled\": \(enabled)\n  }\n]\n"
        }

        #expect(try await state(withTheList: entry("haven-test", enabled: true)) == .on)
        #expect(try await state(withTheList: entry("haven-test", enabled: false)) == .off)
        #expect(try await state(withTheList: entry("other", enabled: true)) == .off)
        #expect(try await state(withTheList: "[]") == .off)
        #expect(try await state(withTheList: nil) == .unknown)
    }

    @Test func aShellThatCannotRunTheCheckGivesNoAnswerAboutTheTool() async throws {
        let haven = try Haven(shell: "#!/bin/sh\necho 'Unknown option'\nexit 1\n")
        defer { haven.folder.remove() }

        #expect(await haven.adapters.state(of: haven.adapter) == .unknown)
    }

    // Each check waits for the file of the other one. So the two only end well when they run together.
    @Test func aSlowToolDoesNotHoldUpTheOthers() async throws {
        let folder = try TestFolder()
        defer { folder.remove() }
        for (own, other) in [("one", "two"), ("two", "one")] {
            let check = "touch $TOOL_HOME/\(own); i=0; while [ ! -e $TOOL_HOME/\(other) ] && [ $i -lt 100 ]; do sleep 0.1; i=$((i+1)); done; [ -e $TOOL_HOME/\(other) ]"
            try folder.write(#"{"id": "\#(own)", "name": "\#(own)", "program": "sh", "check": "\#(check)", "install": "true", "remove": "true"}"#, to: "Adapters/\(own)/adapter.json")
            try folder.write("", to: "copies/\(own)/file")
        }
        let adapters = Adapters(
            folder: folder.url.appending(path: "Adapters", directoryHint: .isDirectory),
            copies: folder.url.appending(path: "copies", directoryHint: .isDirectory),
            marks: .test,
            shell: LoginShell(shell: "/bin/sh", environment: ["PATH": "/usr/bin:/bin", "HOME": folder.path, "TOOL_HOME": folder.path])
        )

        #expect(await adapters.states() == ["one": .on, "two": .on])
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

    @Test func thePathOfTheToolStaysTheSameInAShellScript() throws {
        let path = "/Applications/Someone's \"other\" $apps\\Haven Dev.app/Contents/Helpers/haven"
        let marks = ExtensionMarks(haven: "haven-test", tool: URL(filePath: path, directoryHint: .notDirectory))

        let filled = try marks.filled(in: Data("tool={{tool in a shell}}\nprintf '%s' \"$tool\"".utf8))

        let shell = Process()
        let output = Pipe()
        shell.executableURL = URL(filePath: "/bin/sh")
        shell.arguments = ["-c", String(decoding: filled, as: UTF8.self)]
        shell.standardOutput = output
        try shell.run()
        #expect(String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) == path)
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
        #expect(!FileManager.default.fileExists(atPath: haven.folder.file(haven.copy).path(percentEncoded: false)))
    }

    @Test func aNewVersionOfTheExtensionGoesIntoACopyThatExists() async throws {
        let haven = try Haven()
        defer { haven.folder.remove() }
        _ = await haven.adapters.turnOn(haven.adapter)
        try haven.folder.write("echo {{haven}} 2\n", to: "app/Adapters/test-tool/extension/run.sh")
        try FileManager.default.removeItem(at: haven.folder.file("app/Adapters/test-tool/extension/.hidden/manifest"))
        try haven.folder.write("new\n", to: "app/Adapters/test-tool/extension/more/file")

        await haven.adapters.bringCopiesUpToDate()

        #expect(haven.folder.text(of: "\(haven.copy)/run.sh") == "echo haven-test 2\n")
        #expect(haven.folder.text(of: "\(haven.copy)/more/file") == "new\n")
        #expect(!FileManager.default.fileExists(atPath: haven.folder.file("\(haven.copy)/.hidden/manifest").path(percentEncoded: false)))
    }

    @Test func aToolWithACopyOfItsOwnGetsANewVersionOneTime() async throws {
        let haven = try Haven(update: "testtool update {haven}")
        defer { haven.folder.remove() }
        _ = await haven.adapters.turnOn(haven.adapter)

        await haven.adapters.bringCopiesUpToDate()
        let withoutANewVersion = haven.folder.lines(of: "commands").filter { $0.hasPrefix("update") }
        try haven.folder.write("echo {{haven}} 2\n", to: "app/Adapters/test-tool/extension/run.sh")
        await haven.adapters.bringCopiesUpToDate()
        await haven.adapters.bringCopiesUpToDate()

        #expect(withoutANewVersion.isEmpty)
        #expect(haven.folder.lines(of: "commands").filter { $0.hasPrefix("update") } == ["update haven-test"])
    }

    @Test func anUpdateThatDidNotWorkGetsANewTryAtTheNextStart() async throws {
        let haven = try Haven(update: "testtool update {haven} && test -e $TOOL_HOME/works")
        defer { haven.folder.remove() }
        _ = await haven.adapters.turnOn(haven.adapter)
        try haven.folder.write("echo {{haven}} 2\n", to: "app/Adapters/test-tool/extension/run.sh")

        await haven.adapters.bringCopiesUpToDate()
        try haven.folder.write("", to: "works")
        await haven.adapters.bringCopiesUpToDate()
        await haven.adapters.bringCopiesUpToDate()

        #expect(haven.folder.lines(of: "commands").filter { $0.hasPrefix("update") } == ["update haven-test", "update haven-test"])
    }

    @Test func aNewInstallTakesTheNewVersionToo() async throws {
        let haven = try Haven(update: "testtool update {haven} && false")
        defer { haven.folder.remove() }
        _ = await haven.adapters.turnOn(haven.adapter)
        try haven.folder.write("echo {{haven}} 2\n", to: "app/Adapters/test-tool/extension/run.sh")

        await haven.adapters.bringCopiesUpToDate()
        _ = await haven.adapters.turnOn(haven.adapter)
        await haven.adapters.bringCopiesUpToDate()

        #expect(haven.folder.lines(of: "commands").filter { $0.hasPrefix("update") }.count == 1)
    }

    @Test func aToolInWhichTheUserRemovedTheExtensionGetsNoNewVersion() async throws {
        let haven = try Haven(update: "testtool update {haven}")
        defer { haven.folder.remove() }
        _ = await haven.adapters.turnOn(haven.adapter)
        try haven.folder.write("", to: "extensions")
        try haven.folder.write("echo {{haven}} 2\n", to: "app/Adapters/test-tool/extension/run.sh")

        await haven.adapters.bringCopiesUpToDate()

        #expect(haven.folder.lines(of: "commands").filter { $0.hasPrefix("update") }.isEmpty)
    }

    // The update adds the extension at its end. A removal that runs next to it would be over by then.
    @Test func aRemovalDuringAnUpdateRemovesTheExtension() async throws {
        let haven = try Haven(update: "touch $TOOL_HOME/updates; sleep 1; testtool add {haven} {extension}")
        defer { haven.folder.remove() }
        _ = await haven.adapters.turnOn(haven.adapter)
        try haven.folder.write("echo {{haven}} 2\n", to: "app/Adapters/test-tool/extension/run.sh")
        let adapters = haven.adapters

        let update = Task { await adapters.bringCopiesUpToDate() }
        let updates = haven.folder.file("updates").path(percentEncoded: false)
        for _ in 0..<200 where !FileManager.default.fileExists(atPath: updates) {
            try await Task.sleep(for: .milliseconds(50))
        }
        let state = await adapters.turnOff(haven.adapter)
        await update.value

        #expect(FileManager.default.fileExists(atPath: updates))
        #expect(state == .off)
        #expect(haven.folder.lines(of: "extensions").isEmpty)
    }

    @Test func aToolWithoutTheExtensionGetsNoCopyAtAnUpdate() async throws {
        let haven = try Haven()
        defer { haven.folder.remove() }

        await haven.adapters.bringCopiesUpToDate()

        #expect(!FileManager.default.fileExists(atPath: haven.folder.file(haven.copy).path(percentEncoded: false)))
    }

    @Test func aCopyThatIsCurrentStaysAsItIs() async throws {
        let haven = try Haven()
        defer { haven.folder.remove() }
        _ = await haven.adapters.turnOn(haven.adapter)
        let file = haven.folder.file("\(haven.copy)/run.sh").path(percentEncoded: false)
        let written = try FileManager.default.attributesOfItem(atPath: file)[.systemFileNumber] as? Int

        await haven.adapters.bringCopiesUpToDate()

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
