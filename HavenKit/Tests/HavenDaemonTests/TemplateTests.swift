import Darwin
import Foundation
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenWire

// The templates in the store of the daemon, and a session that starts with the text of one.
struct TemplateEngineTests {
    private func jiraTemplate(_ name: String = "Pick up Jira ticket", project: UUID? = nil) -> Template {
        Template(name: name, icon: "ticket", program: .claudeCode, text: "/jira-auto FCT-{1}", variables: [TemplateVariable(number: 1, question: "Number", kind: .number)], project: project)
    }

    @Test func aSavedTemplateIsInTheStateFileAndASecondSaveChangesIt() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let engine = try haven.engine(haven.store())
        let template = jiraTemplate()
        var renamed = template
        renamed.name = "Start a ticket"

        try engine.saveTemplate(template)
        let added = haven.storedState()?.templates.templates
        try engine.saveTemplate(renamed)

        #expect(added == [template])
        #expect(haven.storedState()?.templates.templates == [renamed])
    }

    @Test func aTemplateThatHavenDoesNotAcceptChangesNothing() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let engine = try haven.engine(haven.store())
        var changes: [HavenChange] = []
        engine.onChange = { changes.append($0) }

        #expect(throws: TemplateError.emptyName) {
            try engine.saveTemplate(jiraTemplate("  "))
        }
        #expect(haven.storedState()?.templates.templates.isEmpty == true)
        #expect(changes.isEmpty)
    }

    @Test func eachChangeOfTheTemplatesIsReportedOneTime() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let engine = try haven.engine(haven.store())
        var changes: [HavenChange] = []
        engine.onChange = { changes.append($0) }
        let template = jiraTemplate()

        try engine.saveTemplate(template)
        try engine.saveTemplate(template)
        try engine.orderTemplates(.byHand)
        try engine.orderTemplates(.byHand)
        try engine.removeTemplate(template.id)
        try engine.removeTemplate(template.id)

        #expect(changes == [.templatesChanged, .templatesChanged, .templatesChanged])
        #expect(haven.storedState()?.templates == TemplateList(order: .byHand))
    }

    @Test func theUserSetsTheOrderOfTheTemplatesByHand() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let engine = try haven.engine(haven.store())
        let templates = ["Review PR", "Hotfix release", "Pick up Jira ticket"].map { jiraTemplate($0) }
        for template in templates {
            try engine.saveTemplate(template)
        }

        try engine.orderTemplates(.byHand, first: [templates[2].id, templates[0].id])

        let stored = try #require(haven.storedState()?.templates)
        #expect(stored.order == .byHand)
        #expect(stored.sorted.map(\.name) == ["Pick up Jira ticket", "Review PR", "Hotfix release"])
    }

    @Test func aTemplateOfARemovedProjectAsksForTheProjectAtTheStart() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let engine = try haven.engine(haven.store())
        let project = try engine.addProject(name: "Shop", folder: haven.folder("user/shop"))
        try engine.saveTemplate(jiraTemplate(project: project.id))
        var changes: [HavenChange] = []
        engine.onChange = { changes.append($0) }

        try engine.removeProject(project.id)

        #expect(haven.storedState()?.templates.templates.first?.project == nil)
        #expect(changes == [.projectRemoved(project.id), .templatesChanged])
    }

    @Test func aTemplateWithAProjectThatDoesNotExistAsksAtTheStart() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let engine = try haven.engine(haven.store())

        try engine.saveTemplate(jiraTemplate(project: UUID()))

        #expect(haven.storedState()?.templates.templates.first?.project == nil)
    }

    @Test func aStateFileOfBeforeTheTemplatesHasNoTemplates() throws {
        let stored = try JSONEncoder().encode(HavenState(havenName: "Test Mac", homeFolder: "/Users/someone"))
        var fields = try #require(try JSONSerialization.jsonObject(with: stored) as? [String: Any])
        fields["templates"] = nil
        let withoutTemplates = try JSONSerialization.data(withJSONObject: fields)

        let state = try JSONDecoder().decode(HavenState.self, from: withoutTemplates)

        #expect(state.templates == TemplateList())
    }

    // MARK: - A session with a text

    @Test func theTextOfATemplateIsTypedIntoTheShellOfANewTerminal() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let project = try engine.addProject(name: "Shop", folder: haven.folder("user/shop"))

        try engine.startSession(project: project.id, program: .terminal, size: haven.size, text: "echo typed-$((40 + 2)) > proof.txt\n\n")

        #expect(try haven.wait { haven.text(in: "\(project.folder)/proof.txt") == "typed-42" })
    }

    // A program with the name of Claude Code. It keeps its arguments and its variables, shows a
    // prompt, marks that it runs, reads one line and keeps that line.
    private func makeClaude(in haven: TestHaven, running: String, proof: String) throws {
        let tools = try haven.folder("tools")
        let script = """
        #!/bin/sh
        printf '%s|' "$@" > '\(running)-arguments'
        env > '\(running)-variables'
        printf 'claude> '
        touch '\(running)'
        read line
        echo "$line" > '\(proof)'
        exec sleep 60

        """
        try haven.makeProgram("\(tools)/claude", script: script)
        // A start file of the user can look at the arguments of the shell and change them.
        for startFile in [".profile", ".zprofile", ".zshrc"] {
            let text = "echo \"$*\" >> '\(running)-seen-by-a-start-file'\nset -- other\nshift\nPATH=\(tools):$PATH\n"
            try Data(text.utf8).write(to: URL(filePath: "\(haven.userHome)/\(startFile)"))
        }
    }

    private func engine(_ store: HavenStore, of haven: TestHaven, shell: String) throws -> HavenEngine {
        try HavenEngine(store: store, paths: haven.paths, environment: haven.environment.merging(["SHELL": shell]) { $1 }, terminfoFolder: nil)
    }

    @Test(arguments: ["/bin/sh", "/bin/zsh", "/bin/bash", "/bin/ksh", "/bin/dash"])
    func anAIToolStartsWithTheTextOfATemplateAsItsPrompt(shell: String) throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try engine(store, of: haven, shell: shell)
        let project = try engine.addProject(name: "Shop", folder: haven.folder("user/shop"))
        let running = haven.file("claude-runs")
        try makeClaude(in: haven, running: running, proof: haven.file("claude-got"))
        let prompt = "-it's \"FCT-415\" $HOME `id` $(id) \\ * !!\n\tsecond line; exit"

        let id = try engine.startSession(project: project.id, program: .claudeCode, size: haven.size, text: prompt)
        #expect(try haven.wait { FileManager.default.fileExists(atPath: running) })

        #expect(haven.text(in: "\(running)-arguments") == "--|\(prompt)|")
        #expect(haven.text(in: "\(running)-variables")?.contains("FCT-415") == false)
        #expect(haven.text(in: "\(running)-seen-by-a-start-file") == "")
        // Each client and the state file get the command.
        #expect(engine.session(id)?.live?.command == SessionProgram.claudeCode.commandWithAPrompt(shell: shell))
        #expect(engine.session(id)?.stored.command == engine.session(id)?.live?.command)
        let state = try String(contentsOf: haven.paths.support.appending(path: "state.json"), encoding: .utf8)
        #expect(!state.contains("FCT-415"))
    }

    @Test func anAIToolThatAsksAQuestionFirstGetsNoTypedText() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let project = try engine.addProject(name: "Shop", folder: haven.folder("user/shop"))
        let running = haven.file("claude-runs")
        let proof = haven.file("claude-got")
        try makeClaude(in: haven, running: running, proof: proof)

        let id = try engine.startSession(project: project.id, program: .claudeCode, size: haven.size, text: "/jira-auto FCT-415")
        #expect(try haven.wait { FileManager.default.fileExists(atPath: running) })

        #expect(try !haven.wait(seconds: 3) { haven.text(in: proof) != nil })
        try engine.report(SessionReport(request: 0, session: id, state: .started, tool: "claude-code", at: .now))
        #expect(try !haven.wait(seconds: 1.5) { haven.text(in: proof) != nil })
        try haven.type("answer\r", in: id)
        #expect(try haven.wait { haven.text(in: proof) == "answer" })
    }

    @Test func theLongestTextFitsAsAPrompt() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let project = try engine.addProject(name: "Shop", folder: haven.folder("user/shop"))
        let running = haven.file("claude-runs")
        try makeClaude(in: haven, running: running, proof: haven.file("claude-got"))
        let longest = String(repeating: "word ", count: HavenEngine.longestStartText / 5) + "ab"

        try engine.startSession(project: project.id, program: .claudeCode, size: haven.size, text: longest)

        #expect(longest.utf8.count == HavenEngine.longestStartText)
        #expect(try haven.wait { FileManager.default.fileExists(atPath: running) })
        #expect(haven.text(in: "\(running)-arguments") == "--|\(longest)|")
    }

    // Haven does not know how this shell passes on an argument.
    @Test func inADifferentShellTheTextIsTypedOnlyAfterTheReportOfTheStart() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let shell = "\(try haven.folder("shells"))/different"
        try haven.makeProgram(shell, script: "#!/bin/sh\nexec /bin/sh \"$@\"\n")
        let engine = try engine(store, of: haven, shell: shell)
        let project = try engine.addProject(name: "Shop", folder: haven.folder("user/shop"))
        let running = haven.file("claude-runs")
        let proof = haven.file("claude-got")
        try makeClaude(in: haven, running: running, proof: proof)

        let id = try engine.startSession(project: project.id, program: .claudeCode, size: haven.size, text: "/jira-auto FCT-415")
        #expect(try haven.wait { FileManager.default.fileExists(atPath: running) })

        #expect(try !haven.wait(seconds: 3) { haven.text(in: proof) != nil })
        try engine.report(SessionReport(request: 0, session: id, state: .started, tool: "claude-code", at: .now))
        #expect(try haven.wait(seconds: 1.7) { haven.text(in: proof) == "/jira-auto FCT-415" })
    }

    @Test func aTextThatIsTooLongStartsNoSession() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let tooLong = String(repeating: "a", count: HavenEngine.longestStartText + 1)
        // The limit counts bytes, as the keeper does. A character of four bytes counts as four.
        let tooManyBytes = String(repeating: "😀", count: HavenEngine.longestStartText / 4 + 1)

        #expect(throws: EngineError.startTextTooLong) {
            try engine.startSession(project: store.state.homeFolderProject.id, program: .terminal, size: haven.size, text: tooLong)
        }
        #expect(throws: EngineError.startTextTooLong) {
            try engine.startSession(project: store.state.homeFolderProject.id, program: .terminal, size: haven.size, text: tooManyBytes)
        }
        #expect(store.state.sessions.isEmpty)
        #expect(SessionDirectory(paths: haven.paths).sessions().isEmpty)
    }

    @Test func aSessionWithoutATextGetsNoKeys() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let project = try engine.addProject(name: "Shop", folder: haven.folder("user/shop"))
        let running = haven.file("claude-runs")
        let proof = haven.file("claude-got")
        try makeClaude(in: haven, running: running, proof: proof)

        let id = try engine.startSession(project: project.id, program: .claudeCode, size: haven.size, text: " \n ")
        #expect(try haven.wait { FileManager.default.fileExists(atPath: running) })
        try engine.report(SessionReport(request: 0, session: id, state: .started, tool: "claude-code", at: .now))

        #expect(try !haven.wait(seconds: 3) { haven.text(in: proof) != nil })
    }
}

// The templates for the clients of the real daemon.
struct TemplateLinkTests {
    private let template = Template(
        name: "Pick up Jira ticket",
        icon: "ticket",
        program: .terminal,
        text: "echo ticket-{1} > proof.txt",
        variables: [TemplateVariable(number: 1, question: "Number", kind: .number)]
    )

    private func save(_ template: Template, with client: TestClient) throws -> Int {
        let request = client.nextRequest()
        try client.send(.saveTemplate(SaveTemplate(request: request, template: template)))
        return request
    }

    @Test func aClientThatFollowsTheTemplatesGetsEachChange() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let follower = try haven.client("follower", followsTemplates: true)
        try follower.send(.watch)
        let atTheStart = try follower.state()?.templates
        let other = try haven.client("other", followsTemplates: true)

        let saved = try other.done(save(template, with: other))
        let added = try follower.templates { !$0.templates.isEmpty }
        try other.send(.orderTemplates(OrderTemplates(request: 20, order: .byHand, templates: [template.id])))
        let ordered = try follower.templates { $0.order == .byHand }
        try other.send(.removeTemplate(RemoveTemplate(request: 21, template: template.id)))
        let removed = try follower.templates { $0.templates.isEmpty }

        #expect(atTheStart == TemplateList())
        #expect(saved != nil)
        #expect(added == TemplateList(templates: [template]))
        #expect(ordered == TemplateList(templates: [template], order: .byHand))
        #expect(removed == TemplateList(order: .byHand))
        #expect(try other.done(21) != nil)
        // The other client does not watch. So it gets only the answers to its requests.
        #expect(try other.templates(seconds: 0.2) == nil)
    }

    @Test func aPortalOfBeforeTheTemplatesGetsNoMessageAboutThem() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let older = try haven.client("older")
        try older.send(.watch)
        _ = try older.state()
        let other = try haven.client("other", followsTemplates: true)

        _ = try other.done(save(template, with: other))
        try other.send(.renameHaven(RenameHaven(request: 20, name: "After the template")))
        let later = try older.wait { message -> HavenInfo? in
            guard case .havenChanged(let haven) = message else {
                return nil
            }
            return haven
        }

        #expect(later?.name == "After the template")
        #expect(!older.received.contains { if case .templatesChanged = $0 { true } else { false } })
    }

    @Test func aNewClientGetsTheTemplatesWithTheState() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let first = try haven.client("first")
        _ = try first.done(save(template, with: first))

        let later = try haven.client("later")
        try later.send(.watch)

        #expect(try later.state()?.templates == TemplateList(templates: [template]))
    }

    @Test func aTemplateWithoutANameGivesTheReasonAndChangesNothing() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let client = try haven.client()
        var nameless = template
        nameless.name = " "

        let failure = try client.failure(save(nameless, with: client))

        #expect(failure?.reason == "A template needs a name.")
        #expect(haven.storedState()?.templates.templates.isEmpty == true)
    }

    @Test func aSessionGetsTheTextOfItsTemplateWithTheValues() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let client = try haven.client()
        let folder = try haven.folder("user/shop")
        let project = try #require(try client.addProject("Shop", folder: folder))

        let session = try client.startSession(in: project, size: haven.size, text: template.text(with: [1: "415"]))

        #expect(session != nil)
        #expect(try haven.wait { haven.text(in: "\(folder)/proof.txt") == "ticket-415" })
    }

    @Test func theConnectionOfPortalFollowsTheTemplates() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let connection = HavenConnection(socket: haven.paths.daemonSocket, client: .portal, name: "test", retryDelay: 0.2)
        let snapshots = Recorder<HavenSnapshot>()
        connection.onChange = { snapshots.add($0) }
        defer { connection.stop() }
        connection.start()
        _ = try haven.wait { snapshots.last?.isLoaded == true }
        let atTheStart = snapshots.last?.templates
        let other = try haven.client("other")

        try await connection.saveTemplate(template)
        let saved = try haven.wait { snapshots.last?.template(template.id) == template }
        try await connection.orderTemplates(.byHand, first: [template.id])
        _ = try other.done(save(Template(name: "From a different device", program: .terminal), with: other))
        let fromTheOther = try haven.wait { snapshots.last?.templates?.templates.count == 2 }
        try await connection.removeTemplate(template.id)

        #expect(atTheStart == TemplateList())
        #expect(saved)
        #expect(fromTheOther)
        #expect(try haven.wait { snapshots.last?.templates?.templates.map(\.name) == ["From a different device"] })
        #expect(snapshots.last?.templates?.order == .byHand)
    }

    // Haven tells a change before it answers the request that made the change. The connection
    // keeps that order. An owner that got the answer first would still have the templates of
    // before the request, and a window would show the old text of a template again.
    @Test func theConnectionTellsTheChangeOfARequestBeforeItsAnswer() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let connection = HavenConnection(socket: haven.paths.daemonSocket, client: .portal, name: "test", retryDelay: 0.2)
        let snapshots = Recorder<HavenSnapshot>()
        let saved = template
        // The owner is slow with the change of the request. With the answer first, the request
        // would return before the owner has that change.
        connection.onChange = { snapshot in
            if snapshot.template(saved.id) != nil {
                Thread.sleep(forTimeInterval: 0.3)
            }
            snapshots.add(snapshot)
        }
        defer { connection.stop() }
        connection.start()
        _ = try haven.wait { snapshots.last?.isLoaded == true }

        try await connection.saveTemplate(saved)

        #expect(snapshots.last?.template(saved.id) == saved)
    }
}
