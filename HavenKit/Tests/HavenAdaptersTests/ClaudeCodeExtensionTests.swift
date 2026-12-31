import Foundation
import HavenCore
import Testing
@testable import HavenAdapters

// The plugin of Claude Code runs one script for each hook event. These tests give the script the
// events as Claude Code 2.1.346 sends them and read what it reports to Haven.
struct ClaudeCodeExtensionTests {
    // A tool in place of `haven`. It writes the words of each call on one line, with tabs between.
    private static let tool = """
    #!/bin/sh
    IFS='\t'
    printf '%s\\n' "$*" >>"$REPORTS"
    """

    private static let subagent = "acb766d6a2c234589"

    // One Claude Code in one session of Haven: a copy of the extension, a folder for the files of
    // the script and the list of the reports.
    private struct Session {
        let folder: TestFolder
        let script: String
        var environment: [String: String]

        init() throws {
            folder = try TestFolder()
            let tool = try folder.write(ClaudeCodeExtensionTests.tool, to: "haven", isProgram: true)
            try ExtensionCopy(of: try Repository.adapter("claude-code"), marks: ExtensionMarks(haven: "haven-test", tool: tool)).write(to: folder.url.appending(path: "copy", directoryHint: .isDirectory))
            script = folder.file("copy/plugin/report.sh").path(percentEncoded: false)
            environment = [
                "PATH": "/usr/bin:/bin",
                "TMPDIR": try folder.folder("tmp").path(percentEncoded: false),
                "HAVEN_SESSION": "abcd2345",
                "HAVEN_TOOL": tool.path(percentEncoded: false),
                "REPORTS": folder.file("reports").path(percentEncoded: false),
            ]
        }

        // Runs the script for one event and gives what it reported. Each report ends with the
        // same words, which are not in the result.
        @discardableResult
        func send(_ event: String, _ input: String = "{}") throws -> [String]? {
            let before = folder.lines(of: "reports").count
            let output = try run(event, input)
            try #require(output.isEmpty, "The script must print nothing.")

            let reports = folder.lines(of: "reports").dropFirst(before)
            try #require(reports.count <= 1)
            guard let words = reports.first?.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) else {
                return nil
            }
            try #require(words.first == "report")
            try #require(words.suffix(6) == ["--tool", "claude-code", "--process", "\(getpid())", "--haven", "haven-test"])
            return Array(words.dropFirst().dropLast(6))
        }

        func run(_ event: String, _ input: String) throws -> String {
            let process = Process()
            let stdin = Pipe()
            let output = Pipe()
            process.executableURL = URL(filePath: "/bin/sh")
            process.arguments = [script, event]
            process.environment = environment
            process.standardInput = stdin
            process.standardOutput = output
            process.standardError = output
            try process.run()
            stdin.fileHandleForWriting.write(Data(input.utf8))
            try stdin.fileHandleForWriting.close()
            let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            try #require(process.terminationStatus == 0)
            return text
        }

        func permission(_ tool: String, _ input: String, agent: String? = nil) -> String {
            let agent = agent.map { "\"agent_id\":\"\($0)\",\"agent_type\":\"general-purpose\"," } ?? ""
            return "{\(agent)\"hook_event_name\":\"PermissionRequest\",\"tool_name\":\"\(tool)\",\"tool_input\":\(input)}"
        }

        func from(_ agent: String) -> String {
            "{\"agent_id\":\"\(agent)\",\"agent_type\":\"general-purpose\"}"
        }

        var bash: String { permission("Bash", "{\"command\":\"npm test\",\"description\":\"Run the tests\"}") }

        // The process of a conversation in the background. It has the variables of the session that
        // first needed the shared program of Claude Code, here a session of a different Haven.
        mutating func moveToTheBackground(from conversation: String?) throws {
            environment["HAVEN_SESSION"] = "wxyz6789"
            environment["HAVEN_TOOL"] = "/usr/bin/false"
            environment["CLAUDE_JOB_DIR"] = try folder.folder("jobs/1ebb2a39").path(percentEncoded: false)
            try tellWhereItCameFrom(conversation)
        }

        func tellWhereItCameFrom(_ conversation: String?) throws {
            let from = conversation.map { ",\"movedFromSessionId\":\"\($0)\"" } ?? ""
            try folder.write("{\"state\":\"working\"\(from)}", to: "jobs/1ebb2a39/state.json")
        }
    }

    @Test func theStartOfClaudeCodeGivesTheConversationAndItsFile() throws {
        let session = try Session()
        defer { session.folder.remove() }

        let report = try session.send("SessionStart", "{\"session_id\":\"4896ead0\",\"transcript_path\":\"/Users/someone/.claude/projects/x/4896ead0.jsonl\",\"source\":\"startup\"}")

        #expect(report == ["started", "--conversation", "4896ead0", "--conversation-file", "/Users/someone/.claude/projects/x/4896ead0.jsonl"])
    }

    @Test func aPromptMeansWorkAndTheEndOfAnAnswerMeansDone() throws {
        let session = try Session()
        defer { session.folder.remove() }

        #expect(try session.send("UserPromptSubmit", "{\"prompt\":\"Run the tests\"}") == ["working"])
        #expect(try session.send("Stop") == ["done"])
        #expect(try session.send("UserPromptSubmit", "{\"prompt\":\"Write a story\"}") == ["working"])
        #expect(try session.send("Interrupt", "{\"source\":\"user\",\"reason\":\"stop\"}") == ["done"])
    }

    @Test(arguments: [
        ("Bash", "{\"command\":\"npm test\",\"description\":\"Run the tests\"}", "Asks to run a command: Run the tests"),
        ("Bash", "{\"command\":\"npm test\"}", "Asks to run: npm test"),
        ("AskUserQuestion", "{\"questions\":[{\"question\":\"Which color do you prefer, red or blue?\",\"header\":\"Color\"}]}", "Which color do you prefer, red or blue?"),
        ("ExitPlanMode", "{\"plan\":\"Step 1\\nStep 2\"}", "Asks you to approve a plan."),
        ("Edit", "{\"file_path\":\"/Users/someone/shop/README.md\",\"old_string\":\"a\"}", "Asks to edit README.md"),
        ("Write", "{\"file_path\":\"/Users/someone/shop/notes.txt\"}", "Asks to write notes.txt"),
        ("Read", "{\"file_path\":\"/etc/hosts\"}", "Asks to read hosts"),
        ("NotebookEdit", "{\"notebook_path\":\"/Users/someone/data.ipynb\"}", "Asks to edit data.ipynb"),
        ("mcp__github__create_issue", "{\"title\":\"Bug\"}", "Asks to use create_issue from github"),
        ("mcp__plugin_my-plugin_database-tools__query", "{}", "Asks to use query from database-tools"),
        ("mcp__plugin_haven-test_haven-test__start_session", "{\"prompt\":\"Hi\"}", "Asks to use Haven: start session"),
        ("WebFetch", "{\"url\":\"https://example.com\"}", "Asks to use WebFetch"),
    ])
    func aPermissionQuestionSaysWhatClaudeCodeAsks(tool: String, input: String, text: String) throws {
        let session = try Session()
        defer { session.folder.remove() }

        #expect(try session.send("PermissionRequest", session.permission(tool, input)) == ["needs-input", "--text", text])
    }

    @Test func theToolsOfAStepEndTheQuestionOfThatStep() throws {
        let session = try Session()
        defer { session.folder.remove() }
        try session.send("UserPromptSubmit")
        try session.send("PermissionRequest", session.bash)

        #expect(try session.send("PostToolBatch") == ["working"])
        #expect(try session.send("Stop") == ["done"])
    }

    @Test func toolsWithoutAQuestionGiveNoReport() throws {
        let session = try Session()
        defer { session.folder.remove() }
        try session.send("UserPromptSubmit")

        #expect(try session.send("PostToolBatch") == nil)
        #expect(try session.send("SubagentStop", session.from(Self.subagent)) == nil)
    }

    @Test func anAnswerNoEndsTheQuestion() throws {
        let session = try Session()
        defer { session.folder.remove() }
        try session.send("UserPromptSubmit")
        try session.send("PermissionRequest", session.bash)

        #expect(try session.send("Interrupt", "{\"source\":\"user\",\"reason\":\"permission_denied\"}") == ["done"])
        #expect(try session.send("UserPromptSubmit") == ["working"])
    }

    @Test func aQuestionOfASubagentWaitsBehindTheQuestionOfClaudeCode() throws {
        let session = try Session()
        defer { session.folder.remove() }
        let question = session.permission("AskUserQuestion", "{\"questions\":[{\"question\":\"Red or blue?\"}]}")
        let command = session.permission("Bash", "{\"command\":\"sleep 25\",\"description\":\"Sleep 25 seconds\"}", agent: Self.subagent)

        #expect(try session.send("UserPromptSubmit") == ["working"])
        #expect(try session.send("PermissionRequest", question) == ["needs-input", "--text", "Red or blue?"])
        #expect(try session.send("PostToolBatch", session.from(Self.subagent)) == nil)
        #expect(try session.send("PermissionRequest", command) == ["needs-input", "--text", "Red or blue?"])
        #expect(try session.send("PostToolBatch") == ["needs-input", "--text", "Asks to run a command: Sleep 25 seconds"])
        #expect(try session.send("Stop") == ["needs-input", "--text", "Asks to run a command: Sleep 25 seconds"])
        #expect(try session.send("PostToolBatch", session.from(Self.subagent)) == ["done"])
        #expect(try session.send("SubagentStop", session.from(Self.subagent)) == nil)
    }

    @Test func aPromptThatArrivesBeforeTheStartOfClaudeCodeStillCountsAsWork() throws {
        let session = try Session()
        defer { session.folder.remove() }
        try session.send("UserPromptSubmit")
        try session.send("SessionStart", "{\"session_id\":\"4896ead0\",\"source\":\"startup\"}")
        try session.send("PermissionRequest", session.permission("Bash", "{\"command\":\"ls\"}", agent: Self.subagent))

        #expect(try session.send("PostToolBatch", session.from(Self.subagent)) == ["working"])
    }

    @Test func theAnswerToAQuestionAlsoEndsTheQuestionsBeforeIt() throws {
        let session = try Session()
        defer { session.folder.remove() }
        try session.send("UserPromptSubmit")
        try session.send("PermissionRequest", session.bash)
        try session.send("PermissionRequest", session.permission("Bash", "{\"command\":\"ls\"}", agent: Self.subagent))

        #expect(try session.send("PostToolBatch", session.from(Self.subagent)) == ["working"])
        #expect(try session.send("PostToolBatch") == nil)
    }

    @Test func aSubagentThatIsGoneTakesOnlyItsOwnQuestionAway() throws {
        let session = try Session()
        defer { session.folder.remove() }
        try session.send("UserPromptSubmit")
        try session.send("PermissionRequest", session.bash)
        try session.send("PermissionRequest", session.permission("Bash", "{\"command\":\"ls\"}", agent: Self.subagent))

        #expect(try session.send("SubagentStop", session.from(Self.subagent)) == ["needs-input", "--text", "Asks to run a command: Run the tests"])
    }

    @Test func anErrorOfTheAIServiceShowsAfterTheQuestionOfASubagent() throws {
        let session = try Session()
        defer { session.folder.remove() }
        try session.send("UserPromptSubmit")
        try session.send("PermissionRequest", session.permission("Bash", "{\"command\":\"ls\"}", agent: Self.subagent))

        #expect(try session.send("StopFailure", "{\"error\":\"rate_limit\"}") == ["needs-input", "--text", "Asks to run: ls"])
        #expect(try session.send("PostToolBatch", session.from(Self.subagent)) == ["needs-input", "--text", "Stopped at a usage limit."])
        #expect(try session.send("UserPromptSubmit") == ["working"])
        #expect(try session.send("Stop") == ["done"])
    }

    @Test func theEndOfASubagentEndsItsQuestion() throws {
        let session = try Session()
        defer { session.folder.remove() }
        try session.send("UserPromptSubmit")
        try session.send("PermissionRequest", session.permission("Bash", "{\"command\":\"ls\"}", agent: Self.subagent))

        #expect(try session.send("SubagentStop", session.from(Self.subagent)) == ["working"])
    }

    @Test func aPromptOfTheUserEndsEachQuestion() throws {
        let session = try Session()
        defer { session.folder.remove() }
        try session.send("UserPromptSubmit")
        try session.send("PermissionRequest", session.permission("Bash", "{\"command\":\"ls\"}", agent: Self.subagent))
        try session.send("Stop")

        #expect(try session.send("UserPromptSubmit", "{\"prompt\":\"Continue with the next step\"}") == ["working"])
    }

    @Test func aTurnThatClaudeCodeStartsItselfKeepsTheQuestionOfASubagent() throws {
        let session = try Session()
        defer { session.folder.remove() }
        try session.send("UserPromptSubmit")
        try session.send("PermissionRequest", session.permission("Bash", "{\"command\":\"ls\"}", agent: Self.subagent))
        try session.send("Stop")

        let report = try session.send("UserPromptSubmit", "{\"prompt\":\"<task-notification>\\n<task-id>a1</task-id>\\n</task-notification>\"}")

        #expect(report == ["needs-input", "--text", "Asks to run: ls"])
    }

    @Test func aNotificationGivesAQuestionThatHadNoOtherEvent() throws {
        let session = try Session()
        defer { session.folder.remove() }
        try session.send("UserPromptSubmit")
        let notification = "{\"message\":\"Claude needs your permission\",\"notification_type\":\"permission_prompt\"}"

        #expect(try session.send("Notification", notification) == ["needs-input", "--text", "Claude needs your permission"])
        #expect(try session.send("PostToolBatch") == ["working"])
    }

    @Test func aNotificationAfterAQuestionChangesNothing() throws {
        let session = try Session()
        defer { session.folder.remove() }
        try session.send("UserPromptSubmit")
        try session.send("PermissionRequest", session.bash)

        #expect(try session.send("Notification", "{\"message\":\"Claude needs your permission\",\"notification_type\":\"permission_prompt\"}") == nil)
    }

    @Test(arguments: [
        ("rate_limit", "Stopped at a usage limit."),
        ("authentication_failed", "Stopped because the login didn't work."),
        ("billing_error", "Stopped because of a billing problem."),
        ("server_error", "Stopped because the AI service had a problem."),
        ("something_new", "Stopped because of an error."),
    ])
    func anErrorOfTheAIServiceNeedsTheUserUntilTheNextPrompt(error: String, text: String) throws {
        let session = try Session()
        defer { session.folder.remove() }
        try session.send("UserPromptSubmit")

        #expect(try session.send("StopFailure", "{\"error\":\"\(error)\",\"last_assistant_message\":\"API Error\"}") == ["needs-input", "--text", text])
        #expect(try session.send("UserPromptSubmit") == ["working"])
    }

    @Test func afterClearClaudeCodeStaysAndAfterExitItIsGone() throws {
        let session = try Session()
        defer { session.folder.remove() }
        try session.send("UserPromptSubmit")
        try session.send("PermissionRequest", session.bash)

        #expect(try session.send("SessionEnd", "{\"reason\":\"clear\"}") == nil)
        #expect(try session.send("SessionStart", "{\"session_id\":\"510edebf\",\"source\":\"clear\"}") == ["started", "--conversation", "510edebf"])
        #expect(try session.send("Stop") == ["done"])
        #expect(try session.send("SessionEnd", "{\"reason\":\"prompt_input_exit\"}") == ["ended"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: "\(session.environment["TMPDIR"] ?? "")haven-claude-code").isEmpty)
    }

    @Test func aQuestionStaysAfterCompact() throws {
        let session = try Session()
        defer { session.folder.remove() }
        try session.send("UserPromptSubmit")
        try session.send("PermissionRequest", session.bash)

        #expect(try session.send("SessionStart", "{\"session_id\":\"510edebf\",\"source\":\"compact\"}") == ["started", "--conversation", "510edebf"])
        #expect(try session.send("Stop") == ["done"])
    }

    @Test func outsideASessionOfHavenTheScriptDoesNothing() throws {
        var session = try Session()
        defer { session.folder.remove() }
        session.environment["HAVEN_SESSION"] = nil

        #expect(try session.send("UserPromptSubmit") == nil)
        #expect(try session.send("PermissionRequest", session.bash) == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: session.environment["TMPDIR"] ?? "").isEmpty)
    }

    @Test func aConversationInTheBackgroundReportsWhereItCameFromUntilClaudeCodeForgetsIt() throws {
        var session = try Session()
        defer { session.folder.remove() }
        try session.moveToTheBackground(from: "before")
        let file = session.folder.file("after.jsonl").path(percentEncoded: false)
        let event = "{\"session_id\":\"after\",\"transcript_path\":\"\(file)\",\"source\":\"fork\",\"prompt\":\"Hi\"}"

        let start = try session.send("SessionStart", event)
        try session.folder.write("{}", to: "after.jsonl")
        let prompt = try session.send("UserPromptSubmit", event)
        try session.tellWhereItCameFrom(nil)
        let end = try session.send("Stop", event)

        #expect(start == ["started", "--moved-from", "before"])
        #expect(prompt == ["working", "--conversation", "after", "--conversation-file", file, "--moved-from", "before"])
        #expect(end == ["done", "--conversation", "after", "--conversation-file", file])
    }

    @Test func afterClearInTheBackgroundTheNewConversationNeedsNoFile() throws {
        var session = try Session()
        defer { session.folder.remove() }
        try session.moveToTheBackground(from: nil)

        #expect(try session.send("SessionEnd", "{\"reason\":\"clear\"}") == nil)
        #expect(try session.send("SessionStart", "{\"session_id\":\"new\",\"transcript_path\":\"/no/new.jsonl\",\"source\":\"clear\"}") == ["started", "--conversation", "new", "--conversation-file", "/no/new.jsonl"])
    }

    @Test func aConversationThatMovedDuringItsWorkGoesOnAfterTheAnswerForASubagent() throws {
        var session = try Session()
        defer { session.folder.remove() }
        try session.moveToTheBackground(from: "before")

        #expect(try session.send("PermissionRequest", session.permission("WebFetch", "{}", agent: Self.subagent)) == ["needs-input", "--text", "Asks to use WebFetch", "--moved-from", "before"])
        #expect(try session.send("PostToolBatch", session.from(Self.subagent)) == ["working", "--moved-from", "before"])
    }

    @Test func aConversationInTheBackgroundReportsAlsoWithNoSessionInItsVariables() throws {
        var session = try Session()
        defer { session.folder.remove() }
        try session.moveToTheBackground(from: "before")
        session.environment["HAVEN_SESSION"] = nil
        session.environment["HAVEN_TOOL"] = nil

        #expect(try session.send("Stop") == ["done", "--moved-from", "before"])
        #expect(try session.send("SessionEnd", "{\"reason\":\"other\"}") == ["ended", "--moved-from", "before"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: "\(session.environment["TMPDIR"] ?? "")haven-claude-code").isEmpty)
    }

    // Grok Build 2.0.31 runs the hooks of the plugins of Claude Code, with these variables.
    @Test(arguments: ["GROK_PLUGIN_ROOT", "CURSOR_PLUGIN_ROOT"])
    func aDifferentToolThatRunsThePluginOfClaudeCodeReportsNothing(variable: String) throws {
        var session = try Session()
        defer { session.folder.remove() }
        session.environment[variable] = "/Users/someone/.claude/plugins/cache/haven/haven/1.2.0"

        #expect(try session.send("SessionStart", "{\"session_id\":\"510edebf\"}") == nil)
        #expect(try session.send("UserPromptSubmit") == nil)
        #expect(try session.send("PermissionRequest", session.bash) == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: session.environment["TMPDIR"] ?? "").isEmpty)
    }

    // Grok Build reads the copy that Claude Code made at the install. Claude Code makes a new one only for
    // a plugin with a new version.
    @Test func theCopyOfClaudeCodeGetsANewVersionToo() throws {
        #expect(try Repository.adapter("claude-code").definition.update == "claude plugin update {haven}@{haven}")
    }

    @Test func eachHookRunsTheScriptWithTheNameOfItsEvent() throws {
        let adapter = try Repository.adapter("claude-code")
        let file = adapter.template.appending(path: "plugin/hooks/hooks.json", directoryHint: .notDirectory)
        let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let events = try #require(json["hooks"] as? [String: [[String: Any]]])

        #expect(Set(events.keys) == ["SessionStart", "UserPromptSubmit", "PermissionRequest", "Notification", "PostToolBatch", "SubagentStop", "Stop", "StopFailure", "Interrupt", "SessionEnd"])
        for (event, groups) in events {
            let hooks = groups.flatMap { $0["hooks"] as? [[String: Any]] ?? [] }
            #expect(hooks.count == 1)
            #expect(hooks.first?["command"] as? String == "/bin/sh")
            #expect(hooks.first?["args"] as? [String] == ["${CLAUDE_PLUGIN_ROOT}/report.sh", event])
            #expect(hooks.first?["async"] as? Bool == true)
        }
    }

    // The test with the real Claude Code runs only on a Mac that has it. It gives Claude Code a
    // config folder of its own, so the Claude Code of the user does not change.
    private static var claudeCodeIsOnThisMac: Bool {
        ExecutableFinder.find("claude", environment: ProcessInfo.processInfo.environment, workingDirectory: "/") != nil
    }

    @Test(.enabled(if: claudeCodeIsOnThisMac)) func theRealClaudeCodeTakesThePluginInAConfigFolderOfTheTestAndGivesItBack() async throws {
        let folder = try TestFolder()
        defer { folder.remove() }
        var environment = ProcessInfo.processInfo.environment
        environment["CLAUDE_CONFIG_DIR"] = try folder.folder("claude").path(percentEncoded: false)
        func adapters(in support: String) -> Adapters {
            Adapters(
                folder: Repository.adapters,
                copies: folder.url.appending(path: "\(support)/Adapters", directoryHint: .isDirectory),
                marks: .test,
                shell: LoginShell(shell: "/bin/sh", environment: environment)
            )
        }
        let first = adapters(in: "Application Support")
        let moved = adapters(in: "Moved Support")
        let adapter = try #require(first.all.first { $0.id == "claude-code" })

        #expect(await first.state(of: adapter) == .off)
        #expect(await first.turnOn(adapter) == .on)
        #expect(await first.turnOn(adapter) == .on)
        #expect(await moved.turnOn(adapter) == .on)
        #expect(await moved.turnOff(adapter) == .off)
        #expect(await first.state(of: adapter) == .off)
    }

    @Test func theCopyOfTheExtensionHasTheNameOfItsHaven() throws {
        let session = try Session()
        defer { session.folder.remove() }

        for file in ["copy/.claude-plugin/marketplace.json", "copy/plugin/.claude-plugin/plugin.json", "copy/plugin/.mcp.json", "copy/plugin/report.sh"] {
            let text = session.folder.text(of: file)
            #expect(text.contains("haven-test"))
            #expect(!text.contains("{{"))
        }
    }

    @Test func thePluginStartsTheToolOfItsHavenAsTheMCPServer() throws {
        struct Config: Decodable {
            struct Server: Decodable, Equatable {
                let command: String
                let args: [String]
            }

            let mcpServers: [String: Server]
        }
        let session = try Session()
        defer { session.folder.remove() }

        let config = try JSONDecoder().decode(Config.self, from: Data(session.folder.text(of: "copy/plugin/.mcp.json").utf8))

        #expect(config.mcpServers == ["haven-test": Config.Server(command: session.folder.file("haven").path(percentEncoded: false), args: ["mcp"])])
    }
}
