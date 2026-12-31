import Foundation
import HavenClient
import HavenCore
import HavenLink
import HavenWire

// What a new session starts with.
struct SessionOrder: Sendable {
    enum Program: Sendable {
        // The shell of the user. With a command, Haven types it.
        case terminal(command: String?)
        // An AI tool by its name or its id: `claude`, or a tool of `TemplateList.tools`. With a
        // prompt, it starts to work on it at once.
        case tool(String, prompt: String?)
        case template(String, values: [Int: String])
    }

    var program: Program
    var project: String?
    var group: String?
    var name: String?
    var size = TerminalSize(columns: 120, rows: 40)
    // Where the caller is. A session with no project goes next to the session of the caller, or
    // into the project of this folder.
    var callingSession: CallingSession?
    var folder: String?
    // For an agent: the text can come from somebody else. See `PromptCheck`.
    var refusesCommands = false
}

extension HavenSnapshot {
    func session(of caller: CallingSession) -> SessionSummary? {
        switch caller {
        case .session(let id): session(id)
        case .background(let job): sessions.first { !$0.isEnded && $0.background == job }
        }
    }
}

// The work of the commands and of the MCP server on one Haven.
struct HavenWork: Sendable {
    let link: ToolLink

    // Opens a Haven, does the work and closes the connection. Without a name, it is the Haven on
    // this Mac.
    static func on<Value: Sendable>(_ haven: String?, _ body: @Sendable (HavenWork) async throws -> Value) async throws -> Value {
        let paths = HavenPaths.standard()
        let link = try await ToolLink.open(HavenPlace.find(haven, paths: paths), paths: paths)
        defer { link.close() }
        return try await body(HavenWork(link: link))
    }

    private var connection: HavenConnection { link.connection }
    var snapshot: HavenSnapshot { link.snapshot }

    private static let longestStart = Duration.seconds(20)
    // Claude Code needs some seconds to start, more with many MCP servers.
    private static let longestStartOfATool = Duration.seconds(15)
    // Claude Code reports a prompt within a second.
    private static let timeForAReport = Duration.seconds(3)

    // MARK: - Sessions

    // From top to bottom, as the sidebar of Portal shows them.
    var listedSessions: [SessionSummary] {
        snapshot.projects.flatMap { snapshot.listedSessions(of: $0.id) }
    }

    func session(_ reference: String) throws -> SessionSummary {
        try Lookup.session(reference, in: snapshot)
    }

    func start(_ order: SessionOrder) async throws -> SessionSummary {
        // The name comes after the start. So a name that Haven refuses must stop the start itself.
        if let name = order.name, name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw CommandFailure("The name of a session can't be empty.")
        }
        var program = SessionProgram.terminal
        var tool: String?
        var text: String?
        var place: (project: UUID, group: UUID?)?
        var filled: (template: Template, values: [String])?

        switch order.program {
        case .terminal(let command):
            text = command
        case .tool(let name, let prompt):
            (program, tool) = try Lookup.program(name, in: snapshot)
            text = prompt
        case .template(let name, let values):
            let template = try Lookup.template(name, in: snapshot)
            program = template.program
            tool = template.tool
            text = try Self.text(of: template, with: values)
            filled = (template, Array(values.values))
            if let project = template.project.flatMap(snapshot.project) {
                place = (project.id, project.group(template.group)?.id)
            }
        }
        if order.project != nil || order.group != nil {
            place = try self.place(project: order.project, group: order.group, of: place?.project)
        }
        let chosen = try place ?? placeOfTheCaller(order)
        if order.refusesCommands, program != .terminal, let text {
            try checkTheFirstPrompt(text, template: filled?.template, values: filled?.values ?? [], program: program, folder: snapshot.project(chosen.project)?.folder)
        }
        // A Haven of before the templates starts the session and types nothing.
        try checkThatHavenKnows(text == nil || snapshot.templates != nil, "a session that starts with a text")

        let id = try await connection.startSession(in: chosen.project, group: chosen.group, program: program, tool: tool, size: order.size, text: text)
        guard let id else {
            throw CommandFailure("Haven didn't give the new session.")
        }
        if let name = order.name {
            do {
                try await connection.renameSession(id, to: name)
            } catch {
                throw CommandFailure("The session \(id.rawValue) started, but it didn't get its name. \(Report.text(of: error))")
            }
        }
        guard let session = try await link.wait(for: Self.longestStart, until: { $0.session(id) }) else {
            throw CommandFailure("The session \(id.rawValue) started, but Haven doesn't show it yet.")
        }
        return session
    }

    // Returns when a new session has its command or its prompt, and an AI tool started to work on
    // it. So a wait after this does not see the state of before it.
    //
    // Haven types a command in a terminal. An AI tool starts with its prompt. It reports nothing
    // while it still starts, while it asks the user if they trust the folder, and without the
    // plugin of Haven.
    func waitUntilTheProgramHasTheStartText(in session: SessionSummary) async throws {
        do {
            try await SessionTalk(session.id, of: link).type(Typing())
        } catch {
            throw CommandFailure("The session \(session.id.rawValue) started, but its text wasn't typed. \(Report.text(of: error))")
        }
        guard session.isOfAnAITool else {
            return
        }
        let started = try await link.wait(for: Self.longestStartOfATool) { snapshot -> Bool? in
            guard let current = snapshot.session(session.id), !current.isEnded else {
                return true
            }
            // A tool of an adapter is the tool of the session before it reports.
            let hasItsTool = session.tool == nil && current.tool != nil
            return hasItsTool || current.activity != nil ? true : nil
        }
        if started != nil {
            try await waitForTheReport(of: session.id)
        }
    }

    private static func text(of template: Template, with values: [Int: String]) throws -> String {
        let numbers = Set(template.variables.map(\.number))
        if let unknown = values.keys.sorted().first(where: { !numbers.contains($0) }) {
            throw CommandFailure("The template \(template.name) has no value \(unknown).")
        }
        var complete = values
        for variable in template.variables {
            let value = values[variable.number] ?? variable.firstValue
            guard variable.accepts(value) else {
                throw CommandFailure(problem(with: value, for: variable, of: template))
            }
            complete[variable.number] = value
        }
        return template.text(with: complete)
    }

    private static func problem(with value: String, for variable: TemplateVariable, of template: Template) -> String {
        let asked = "\(variable.question) (value \(variable.number) of the template \(template.name))"
        if variable.asksForAChoice {
            return "\(asked) must be one of these: \(variable.choices.joined(separator: ", "))."
        }
        if value.isEmpty {
            return "\(asked) is missing."
        }
        return variable.kind == .number ? "\(asked) must be a number." : "\(asked) isn't valid."
    }

    // `known` is the project of a template. It counts when the caller gives only a group.
    private func place(project: String?, group: String?, of known: UUID? = nil) throws -> (project: UUID, group: UUID?) {
        guard let group else {
            guard let project else {
                throw CommandFailure("Give a project.")
            }
            return (try Lookup.project(project, in: snapshot).id, nil)
        }
        if project == nil, let known = known.flatMap(snapshot.project), let found = try? Lookup.group(group, in: known) {
            return (known.id, found.id)
        }
        let found = try Lookup.group(group, project: project, in: snapshot)
        return (found.project.id, found.group.id)
    }

    private func placeOfTheCaller(_ order: SessionOrder) throws -> (project: UUID, group: UUID?) {
        // The session and the folder of the caller say nothing about a Haven on a different Mac.
        if link.place.isThisMac {
            if let session = order.callingSession.flatMap(snapshot.session(of:)) {
                return (session.project, snapshot.group(of: session)?.id)
            }
            if let folder = order.folder, let project = project(ofFolder: folder) {
                return (project.id, nil)
            }
        }
        guard let home = snapshot.projects.first(where: \.isHomeFolder) else {
            throw CommandFailure("Give a project.")
        }
        return (home.id, nil)
    }

    // The project with the longest folder that holds this folder, as Haven chooses it itself.
    private func project(ofFolder folder: String) -> Project? {
        let path = URL(filePath: folder, directoryHint: .isDirectory).resolvingSymlinksInPath().path(percentEncoded: false)
        return snapshot.projects
            .filter { path == $0.folder || path.hasPrefix($0.folder.hasSuffix("/") ? $0.folder : "\($0.folder)/") || path == "\($0.folder)/" }
            .max { $0.folder.count < $1.folder.count }
    }

    func read(_ session: SessionSummary, lines: Int) async throws -> SessionText {
        guard !session.isEnded else {
            throw CommandFailure("The session \(session.shownName) ended, so there is nothing to read anymore.")
        }
        return try await SessionTalk(session.id, of: link).text(lines: lines)
    }

    // Types the text and then the keys. For an AI tool that got a prompt, it returns when the tool
    // works on it.
    func type(_ text: String?, keys: [KeyPress], in session: SessionSummary) async throws {
        guard !session.isEnded else {
            throw CommandFailure("The session \(session.shownName) ended, so nothing can be typed in it.")
        }
        var cleaned = text.map(TemplateText.cleaned) ?? ""
        // The Enter key follows the text.
        while cleaned.last?.isNewline == true {
            cleaned.removeLast()
        }
        guard !cleaned.isEmpty || !keys.isEmpty else {
            throw CommandFailure("There is nothing to type.")
        }
        // Claude Code takes a choice of a question without the Enter key.
        let canAnswerAQuestion = session.activity == .needsInput && (!cleaned.isEmpty || keys.contains { !$0.movesOnly })
        try await SessionTalk(session.id, of: link).type(Typing(text: cleaned.isEmpty ? nil : cleaned, keys: keys))
        if keys.contains(KeyPress(.enter)) || canAnswerAQuestion {
            try await waitForTheReport(of: session.id)
        }
    }

    private func waitForTheReport(of session: SessionID) async throws {
        guard snapshot.session(session)?.isOfAnAITool == true else {
            return
        }
        _ = try await link.wait(for: Self.timeForAReport) { snapshot in
            snapshot.session(session)?.activity == .working || snapshot.session(session)?.isEnded != false ? true : nil
        }
    }

    func rename(_ session: SessionSummary, to name: String) async throws {
        try await connection.renameSession(session.id, to: name)
    }

    // With only a group, the session goes to the group of its own project when that project has it.
    func move(_ session: SessionSummary, project: String?, group: String?) async throws {
        try checkThatHavenKnows(snapshot.knowsGroups, "moving a session")
        let place = try place(project: project, group: group, of: session.project)
        try await connection.moveSession(session.id, to: place.project, group: place.group)
    }

    // An ended session that the lists still show leaves them.
    func end(_ session: SessionSummary) async throws {
        guard !session.isEnded else {
            try await connection.closeSession(session.id)
            return
        }
        try await connection.endSession(session.id)
        _ = try await link.wait(for: .seconds(8)) { snapshot in
            snapshot.session(session.id)?.isEnded == false ? nil : true
        }
    }

    // MARK: - Projects and groups

    func addProject(folder: String, name: String?) async throws -> Project {
        var folder = folder
        while folder.count > 1, folder.hasSuffix("/") {
            folder.removeLast()
        }
        let name = name ?? URL(filePath: folder).lastPathComponent
        guard let id = try await connection.addProject(name: name, folder: folder), let project = try await link.wait(for: .seconds(5), until: { $0.project(id) }) else {
            throw CommandFailure("Haven didn't give the new project.")
        }
        return project
    }

    func rename(_ project: Project, to name: String) async throws {
        try await connection.renameProject(project.id, to: name)
    }

    func remove(_ project: Project, endsSessions: Bool) async throws {
        let running = snapshot.sessions.count { $0.project == project.id && !$0.isEnded }
        guard running == 0 || endsSessions else {
            throw SessionsStillRun(count: running, project: project.name)
        }
        try await connection.removeProject(project.id)
    }

    // A Haven on a different Mac can be of an older version. It closes the connection at a request
    // that it does not know.
    private func checkThatHavenKnows(_ isKnown: Bool, _ what: String) throws {
        guard isKnown else {
            throw CommandFailure("That Haven is too old for \(what). Update it first.")
        }
    }

    func addGroup(_ name: String, to project: Project) async throws -> ProjectGroup {
        try checkThatHavenKnows(snapshot.knowsGroups, "groups")
        guard let id = try await connection.addGroup(to: project.id, name: name), let group = try await link.wait(for: .seconds(5), until: { $0.project(project.id)?.group(id) }) else {
            throw CommandFailure("Haven didn't give the new group.")
        }
        return group
    }

    func rename(_ group: ProjectGroup, to name: String) async throws {
        try await connection.renameGroup(group.id, to: name)
    }

    // Without `endsSessions`, the sessions of the group stay in its project.
    func remove(_ group: ProjectGroup, endsSessions: Bool) async throws {
        try await connection.removeGroup(group.id, endsSessions: endsSessions)
    }

    // MARK: - Templates

    func save(_ change: TemplateChange, of existing: Template?) async throws -> Template {
        try checkThatHavenKnows(snapshot.templates != nil, "templates")
        var template = existing ?? Template(name: "", program: .claudeCode)
        template.name = change.name ?? template.name
        if let program = change.program {
            (template.program, template.tool) = try Lookup.program(program, in: snapshot)
        }
        template.icon = change.icon ?? template.icon
        template.text = change.text ?? template.text
        if change.forgetsTheProject {
            template.project = nil
            template.group = nil
        }
        if change.project != nil || change.group != nil {
            let place = try place(project: change.project, group: change.group, of: template.project)
            template.project = place.project
            template.group = place.group
        }

        template.variables = Template.variables(for: TemplateText.cleaned(template.text), from: template.variables)
        for (number, value) in change.values {
            guard let index = template.variables.firstIndex(where: { $0.number == number }) else {
                throw CommandFailure("The text of the template has no {\(number)}.")
            }
            template.variables[index].question = value.question ?? template.variables[index].question
            template.variables[index].choices = value.choices ?? template.variables[index].choices
            template.variables[index].kind = value.kind ?? (value.choices == nil ? template.variables[index].kind : .choice)
        }
        try await connection.saveTemplate(template)
        return try template.cleaned()
    }

    func remove(_ template: Template) async throws {
        try await connection.removeTemplate(template.id)
    }

    // MARK: - Devices

    var devices: [DeviceView] {
        snapshot.devices.map(DeviceView.init)
    }

    func startPairing(keepsAnOpenPairing: Bool = false) async throws -> LinkPairing {
        try await connection.startPairing(keepsAnOpenPairing: keepsAnOpenPairing)
    }

    func remove(_ device: Device) async throws {
        try await connection.removeDevice(device.id)
    }
}

struct SessionsStillRun: Error {
    let count: Int
    let project: String

    var sentence: String {
        "\(count == 1 ? "1 session" : "\(count) sessions") of \(project) still \(count == 1 ? "runs" : "run")."
    }
}

// The parts of a template that a command or an agent gives. Each other part stays as it is.
struct TemplateChange: Sendable {
    struct Value: Sendable {
        var question: String?
        var kind: TemplateVariable.Kind?
        var choices: [String]?
    }

    var name: String?
    // `terminal`, `claude`, or the name or the id of a different AI tool.
    var program: String?
    var text: String?
    var icon: String?
    var project: String?
    var group: String?
    var forgetsTheProject = false
    var values: [Int: Value] = [:]
}
