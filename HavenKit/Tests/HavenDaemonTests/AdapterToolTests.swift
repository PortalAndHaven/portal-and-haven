import Foundation
import HavenAdapters
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenWire

// The AI tools that Haven starts with the commands of their adapter, such as Codex and Antigravity CLI.
struct AdapterToolTests {
    // A Haven with two adapters. The program of the first one keeps its arguments, tells its terminal
    // each status that the test types (OSC 7501), and runs on.
    private struct Tools {
        let haven: TestHaven
        let store: HavenStore
        let engine: HavenEngine
        let project: Project

        init(on tools: [String] = ["test-tool"], shell: String? = nil, runsSlashCommands: AdapterDefinition.SlashCommands? = nil) throws {
            haven = try TestHaven()
            store = try haven.store()
            for tool in tools {
                try FileManager.default.createDirectory(at: haven.paths.extensions.appending(path: tool), withIntermediateDirectories: true)
            }
            let folder = try haven.folder("tools")
            try haven.makeProgram("\(folder)/testtool", script: """
            #!/bin/sh
            printf '%s|' "$@" > '\(haven.file("arguments")).new'
            mv '\(haven.file("arguments")).new' '\(haven.file("arguments"))'
            while read -r status; do printf '\\033]7501;%s\\007' "$status"; done

            """)
            var environment = haven.environment
            environment["PATH"] = "\(folder):/usr/bin:/bin"
            if let shell {
                try haven.makeProgram("\(folder)/\(shell)", script: "#!/bin/sh\nexec /bin/sh \"$@\"\n")
                environment["SHELL"] = "\(folder)/\(shell)"
            }
            engine = try HavenEngine(
                store: store,
                paths: haven.paths,
                environment: environment,
                terminfoFolder: nil,
                adapters: [
                    Self.adapter("test-tool", name: "Test Tool", program: "testtool", prompt: "testtool --prompt={prompt}", runsSlashCommands: runsSlashCommands),
                    Self.adapter("claude-code", name: "Claude Code", program: "claude", prompt: nil),
                ]
            )
            project = try engine.addProject(name: "Shop", folder: haven.folder("user/shop"))
        }

        private static func adapter(_ id: String, name: String, program: String, prompt: String?, runsSlashCommands: AdapterDefinition.SlashCommands? = nil) -> AdapterDefinition {
            AdapterDefinition(
                id: id,
                name: name,
                program: program,
                check: "true",
                install: "true",
                remove: "true",
                startWithAPrompt: prompt,
                runsSlashCommands: runsSlashCommands
            )
        }

        func start(text: String? = nil) throws -> SessionID {
            let id = try engine.startSession(project: project.id, program: .other, tool: "test-tool", size: haven.size, text: text)
            #expect(try haven.wait(engine) { haven.text(in: haven.file("arguments")) != nil })
            return id
        }

        func tell(_ status: String, in id: SessionID, until condition: (SessionSummary) -> Bool) throws -> SessionSummary {
            try haven.type("\(status)\r", in: id)
            _ = try haven.wait(engine) { try condition(summary(id)) }
            return try summary(id)
        }

        func summary(_ id: SessionID) throws -> SessionSummary {
            SessionSummary(try #require(engine.session(id)))
        }
    }

    // MARK: - The start

    @Test func aToolStartsWithTheCommandOfItsAdapterAndIsTheToolOfTheSession() throws {
        let tools = try Tools()
        defer { tools.haven.cleanUp() }

        let id = try tools.start()

        let summary = try tools.summary(id)
        #expect(tools.haven.text(in: tools.haven.file("arguments")) == "|")
        #expect(summary.program == .other)
        #expect(summary.tool == "test-tool")
        #expect(summary.toolName == "Test Tool")
        #expect(summary.programName == "Test Tool")
        #expect(summary.command == ["testtool"])
        #expect(summary.isOfAnAITool)
        #expect(summary.activity == nil)
    }

    @Test func aToolGetsItsPromptInOnePieceAndNoFileHasIt() throws {
        let tools = try Tools()
        defer { tools.haven.cleanUp() }
        let prompt = "it's \"TT-415\" $HOME `id` $(id) \\ * !!\n\tsecond line; exit"

        _ = try tools.start(text: prompt)

        #expect(tools.haven.text(in: tools.haven.file("arguments")) == "--prompt=\(prompt)|")
        let state = try String(contentsOf: tools.haven.paths.support.appending(path: "state.json"), encoding: .utf8)
        #expect(!state.contains("TT-415"))
    }

    // A typed prompt and its Enter key could answer a question that the tool asks first.
    @Test func aToolGetsItsPromptAsAnArgumentInAShellThatHavenDoesNotKnow() throws {
        let tools = try Tools(shell: "nu")
        defer { tools.haven.cleanUp() }

        let id = try tools.start(text: "it's $HOME\nsecond line")

        #expect(tools.haven.text(in: tools.haven.file("arguments")) == "--prompt=it's $HOME\nsecond line|")
        #expect(try tools.summary(id).command == ["testtool"])
    }

    @Test func aPromptThatStartsWithAnExclamationMarkGetsASpaceBeforeIt() throws {
        let tools = try Tools()
        defer { tools.haven.cleanUp() }

        _ = try tools.start(text: "!touch file")

        #expect(tools.haven.text(in: tools.haven.file("arguments")) == "--prompt= !touch file|")
    }

    @Test(arguments: [
        (nil, "--prompt=\u{200B}/goal make \u{200B}/tea|"),
        (.nowhere, "--prompt=/goal make /tea|"),
        (.atTheStart, "--prompt=\u{200B}/goal make /tea|"),
        (.everywhere, "--prompt=\u{200B}/goal make \u{200B}/tea|"),
    ] as [(AdapterDefinition.SlashCommands?, String)])
    func onlyAToolThatRunsSlashCommandsGetsAMarkBeforeTheSlash(runsSlashCommands: AdapterDefinition.SlashCommands?, arguments: String) throws {
        let tools = try Tools(runsSlashCommands: runsSlashCommands)
        defer { tools.haven.cleanUp() }

        _ = try tools.start(text: "/goal make /tea")

        #expect(tools.haven.text(in: tools.haven.file("arguments")) == arguments)
    }

    @Test func aToolWhoseSwitchIsOffDoesNotStart() throws {
        let tools = try Tools(on: [])
        defer { tools.haven.cleanUp() }

        #expect(throws: EngineError.toolIsOff("Test Tool")) {
            try tools.engine.startSession(project: tools.project.id, program: .other, tool: "test-tool", size: tools.haven.size)
        }
        #expect(tools.engine.sessions().isEmpty)
    }

    @Test(arguments: [nil, "", "other", "claude-code", "../test-tool"])
    func aToolThatNoAdapterCanStartDoesNotStart(tool: String?) throws {
        let tools = try Tools(on: ["test-tool", "claude-code"])
        defer { tools.haven.cleanUp() }

        #expect(throws: EngineError.cannotStartProgram) {
            try tools.engine.startSession(project: tools.project.id, program: .other, tool: tool, size: tools.haven.size)
        }
    }

    // MARK: - The list of the tools

    @Test func theTemplatesHaveTheToolsWhoseSwitchIsOn() throws {
        let tools = try Tools(on: [])
        defer { tools.haven.cleanUp() }
        var changes: [HavenChange] = []
        tools.engine.onChange = { changes.append($0) }
        let folder = tools.haven.paths.extensions.appending(path: "test-tool")

        tools.engine.lookAtTheTools()
        let whileOff = tools.engine.templates.tools
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        tools.engine.lookAtTheTools()
        tools.engine.lookAtTheTools()
        let whileOn = tools.engine.templates.tools
        try FileManager.default.removeItem(at: folder)
        tools.engine.lookAtTheTools()

        #expect(whileOff == nil)
        #expect(whileOn == [AITool(id: "test-tool", name: "Test Tool", runsCommandsAnywhere: true)])
        #expect(tools.engine.templates.tools == nil)
        #expect(changes == [.templatesChanged, .templatesChanged])
        #expect(tools.haven.storedState()?.templates.tools == nil)
    }

    @Test func aTemplateKeepsItsTool() throws {
        let tools = try Tools()
        defer { tools.haven.cleanUp() }
        let template = Template(name: "Review", program: .other, text: "Review the last commit", tool: "test-tool")

        try tools.engine.saveTemplate(template)

        #expect(tools.haven.storedState()?.templates.templates == [template])
    }

    // MARK: - The status of the tool

    @Test func theStatusOfAToolGivesTheStateAndTheNameOfItsSession() throws {
        let tools = try Tools()
        defer { tools.haven.cleanUp() }
        let id = try tools.start()
        let title = Data("Fix the tests".utf8).base64EncodedString()
        let question = Data("Approve Bash: npm test".utf8).base64EncodedString()

        let working = try tools.tell("state=working:app=test", in: id) { $0.activity == .working }
        let asking = try tools.tell("state=blocked:kind=permission:app=test:title=\(title):msg=\(question)", in: id) { $0.activity == .needsInput }
        let done = try tools.tell("state=done:app=test:title=\(title)", in: id) { $0.activity == .done }

        #expect(working.activity == .working)
        #expect(working.name == nil)
        #expect(asking.activity == .needsInput)
        #expect(asking.activityText == "Approve Bash: npm test")
        #expect(asking.name == "Fix the tests")
        #expect(done.activity == .done)
        #expect(done.name == "Fix the tests")
    }
}
