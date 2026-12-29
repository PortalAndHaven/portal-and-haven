import Foundation
import HavenCore
import HavenLink
import HavenWire

// The projects, the sessions and the templates of the demo. A request of Portal changes them only
// in memory, with the rules and the reasons of a real Haven.
struct DemoState {
    struct Answer {
        // Haven tells a change before it answers the request that made the change.
        var changes: [LinkMessage] = []
        var reply: LinkMessage
        var ended: [SessionID] = []
        var started: Started?
    }

    struct Started {
        let session: SessionSummary
        var text: String?
        var continuesAnEarlierSession = false
    }

    private struct Refusal: Error {
        let reason: String

        static let noProject = Refusal(reason: "This project no longer exists.")
        static let noGroup = Refusal(reason: "This group no longer exists.")
        static let noSession = Refusal(reason: "This session no longer exists.")
        static let needsAMac = Refusal(reason: "This isn't part of the demo. It works with Haven on your own Mac.")
        static let noFile = Refusal(reason: "This file isn't part of the demo. With Haven on your own Mac, you can open your own files.")
    }

    static let home = "/Users/demo"

    let haven: HavenInfo
    private(set) var projects: [Project] = []
    private(set) var sessions: [SessionSummary] = []
    private(set) var templates = TemplateList(templates: SampleProjects.templates)
    private(set) var colorsAndFont = ColorsAndFont.fromHaven

    init(haven: HavenInfo, now: Date = .now) {
        self.haven = haven
        let group = ProjectGroup(id: UUID(), name: SampleProjects.groupName)
        for sample in SampleProjects.all {
            let hasTheGroup = sample.sessions.contains(where: \.isInTheGroup)
            let order = (hasTheGroup ? [.group(group.id)] : []) + sample.sessions.map { ProjectItem.session($0.id) }
            let project = Project(id: UUID(), name: sample.name, folder: "\(Self.home)/\(sample.name)", groups: hasTheGroup ? [group] : [], sessionOrder: order.compactMap(\.session), listOrder: order)
            projects.append(project)
            for session in sample.sessions {
                sessions.append(SessionSummary(
                    id: session.id,
                    project: project.id,
                    program: session.program,
                    command: [],
                    folder: project.folder,
                    name: session.name,
                    nameOfTheUser: session.name,
                    earlierNames: [],
                    programCanChangeTheName: false,
                    startedAt: now.addingTimeInterval(Double(sessions.count) - 3600),
                    endedAt: session.exitCode == nil ? nil : now,
                    exitCode: session.exitCode,
                    endedOnRequest: false,
                    windows: session.exitCode == nil ? 0 : nil,
                    tool: session.program == .claudeCode ? Self.claudeCode : nil,
                    activity: session.activity,
                    activityText: session.text,
                    canContinue: session.exitCode == nil ? nil : true,
                    group: session.isInTheGroup ? group.id : nil
                ))
            }
        }
    }

    private static let claudeCode = "claude-code"

    var welcome: LinkWelcome {
        LinkWelcome(haven: haven, macKind: .laptop, colorsAndFont: colorsAndFont, takesFiles: true, givesFiles: true, ordersProjects: true)
    }

    var all: LinkState {
        LinkState(projects: projects, sessions: sessions, templates: templates)
    }

    func session(_ id: SessionID) -> SessionSummary? {
        sessions.first { $0.id == id }
    }

    // What the program of the session does now. Nil when the session is gone.
    mutating func setActivity(_ activity: SessionActivity, of id: SessionID) -> LinkMessage? {
        guard let index = sessions.firstIndex(where: { $0.id == id }), sessions[index].isOfAnAITool else {
            return nil
        }
        sessions[index].activity = activity
        sessions[index].activityText = nil
        return .sessionChanged(sessions[index])
    }

    // MARK: - Requests

    // Nil for a message that asks nothing.
    mutating func answer(_ message: LinkMessage) -> Answer? {
        do {
            return try answerOrRefuse(message)
        } catch {
            let reason = (error as? Refusal)?.reason ?? "\(error)"
            return message.requestNumber.map { Answer(reply: .failed(LinkFailure(request: $0, reason: reason))) }
        }
    }

    private mutating func answerOrRefuse(_ message: LinkMessage) throws -> Answer? {
        switch message {
        case .addProject(let request):
            let project = Project(id: UUID(), name: try name(request.name, longest: Project.longestName, of: "project"), folder: request.folder, groups: [], sessionOrder: [], listOrder: [])
            projects.append(project)
            return Answer(changes: [.projectChanged(project)], reply: .done(LinkDone(request: request.request, project: project.id)))
        case .renameProject(let request):
            let index = try index(ofProject: request.project)
            let name = try name(request.name, longest: Project.longestName, of: "project")
            projects[index].name = name
            return Answer(changes: [.projectChanged(projects[index])], reply: done(request.request))
        case .removeProject(let request):
            let project = projects[try index(ofProject: request.project)]
            let ended = sessions.filter { $0.project == project.id }.map(\.id)
            projects.removeAll { $0.id == project.id }
            sessions.removeAll { $0.project == project.id }
            templates.forgetProject(project.id)
            return Answer(changes: [.removed(LinkRemoval(projects: [project.id])), .templatesChanged(templates)], reply: done(request.request), ended: ended)
        case .orderProjects(let request):
            projects = projects.inOrder(of: request.projects, by: \.id)
            return Answer(changes: [.projectOrderChanged(ProjectOrderChange(projects: projects.map(\.id)))], reply: done(request.request))
        case .addGroup(let request): return try addGroup(request)
        case .renameGroup(let request):
            let (project, group) = try place(ofGroup: request.group)
            let name = try name(request.name, longest: ProjectGroup.longestName, of: "group")
            projects[project].groups?[group].name = name
            return Answer(changes: [.projectChanged(projects[project])], reply: done(request.request))
        case .removeGroup(let request): return try removeGroup(request)
        case .moveGroup(let request):
            let (project, _) = try place(ofGroup: request.group)
            setOrder(items(of: project).moving(.group(request.group), before: request.before), ofProjectAt: project)
            return Answer(changes: [.projectChanged(projects[project])], reply: done(request.request))
        case .moveSession(let request): return try move(request)
        case .startSession(let request): return try start(request)
        case .continueSession(let request): return try continueSession(request)
        case .endSession(let request): return try remove(request.session, request: request.request)
        case .closeSession(let request): return try remove(request.session, request: request.request)
        case .renameSession(let request):
            let index = try index(ofSession: request.session)
            let name = try name(request.name, longest: SessionSummary.longestName, of: "session")
            sessions[index].name = name
            sessions[index].nameOfTheUser = name
            sessions[index].programCanChangeTheName = false
            return Answer(changes: [.sessionChanged(sessions[index])], reply: done(request.request))
        case .allowNameChange(let request):
            let index = try index(ofSession: request.session)
            sessions[index].programCanChangeTheName = request.allowed
            sessions[index].nameOfTheUser = request.allowed ? nil : sessions[index].name
            return Answer(changes: [.sessionChanged(sessions[index])], reply: done(request.request))
        case .programCheck(let request):
            return Answer(reply: .programChecked(LinkProgramCheck(request: request.request, programRuns: false)))
        case .saveTemplate(let request):
            try templates.save(request.template)
            return Answer(changes: [.templatesChanged(templates)], reply: done(request.request))
        case .removeTemplate(let request):
            templates.remove(request.template)
            return Answer(changes: [.templatesChanged(templates)], reply: done(request.request))
        case .orderTemplates(let request):
            templates.order = request.order
            if let first = request.templates {
                templates.put(first: first)
            }
            return Answer(changes: [.templatesChanged(templates)], reply: done(request.request))
        case .changeColorsAndFont(let request):
            colorsAndFont = request.colorsAndFont
            return Answer(changes: [.colorsAndFontChanged(ColorsAndFontChange(colorsAndFont: colorsAndFont))], reply: done(request.request))
        case .appearanceRequest(let request):
            return Answer(reply: .appearance(LinkAppearance(request: request.request, lines: Self.look)))
        case .folderRequest(let request): return folders(request)
        case .memoryRequest(let request):
            return Answer(reply: .memory(LinkMemory(request: request.request, sessions: [])))
        case .storeFile(let request): return store(request)
        case .readFile(let request): return try read(request)
        default: throw Refusal.needsAMac
        }
    }

    private func done(_ request: Int) -> LinkMessage {
        .done(LinkDone(request: request))
    }

    private func name(_ text: String, longest: Int, of thing: String) throws -> String {
        let name = PlainText.name(text, longest: longest)
        guard !name.isEmpty else {
            throw Refusal(reason: "A \(thing) needs a name.")
        }
        return name
    }

    private func index(ofProject id: UUID) throws -> Int {
        guard let index = projects.firstIndex(where: { $0.id == id }) else {
            throw Refusal.noProject
        }
        return index
    }

    private func index(ofSession id: SessionID) throws -> Int {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else {
            throw Refusal.noSession
        }
        return index
    }

    private func place(ofGroup id: UUID) throws -> (project: Int, group: Int) {
        for (project, value) in projects.enumerated() {
            if let group = value.groups?.firstIndex(where: { $0.id == id }) {
                return (project, group)
            }
        }
        throw Refusal.noGroup
    }

    // MARK: - The one order of a project

    private func items(of project: Int) -> [ProjectItem] {
        projects[project].listOrder ?? []
    }

    private mutating func setOrder(_ items: [ProjectItem], ofProjectAt index: Int) {
        projects[index].listOrder = items
        projects[index].sessionOrder = items.compactMap(\.session)
    }

    private func members(of group: UUID) -> Set<ProjectItem> {
        Set(sessions.filter { $0.group == group }.map { .session($0.id) })
    }

    private mutating func addGroup(_ request: AddGroup) throws -> Answer {
        let project = try index(ofProject: request.project)
        let group = ProjectGroup(id: UUID(), name: try name(request.name, longest: ProjectGroup.longestName, of: "group"))
        var items = items(of: project)
        let afterTheLastGroup = items.lastIndex { $0.group != nil }.map { $0 + 1 } ?? 0
        items.insert(.group(group.id), at: request.before.flatMap(items.firstIndex) ?? afterTheLastGroup)
        projects[project].groups = (projects[project].groups ?? []) + [group]
        setOrder(items, ofProjectAt: project)
        return Answer(changes: [.projectChanged(projects[project])], reply: .done(LinkDone(request: request.request, group: group.id)))
    }

    // The sessions of the group take its place in the project, or they end.
    private mutating func removeGroup(_ request: RemoveGroup) throws -> Answer {
        let (project, group) = try place(ofGroup: request.group)
        let members = members(of: request.group)
        var items = items(of: project)
        let ofTheGroup = items.filter(members.contains)
        items.removeAll(where: members.contains)
        let place = items.firstIndex(of: .group(request.group)) ?? items.count
        items.removeAll { $0 == .group(request.group) }
        if !request.endsSessions {
            items.insert(contentsOf: ofTheGroup, at: min(place, items.count))
        }
        projects[project].groups?.remove(at: group)
        setOrder(items, ofProjectAt: project)
        templates.forgetGroup(request.group)

        let ids = ofTheGroup.compactMap(\.session)
        var changes = [LinkMessage.projectChanged(projects[project]), .templatesChanged(templates)]
        if request.endsSessions {
            sessions.removeAll { ids.contains($0.id) }
            changes.append(.removed(LinkRemoval(sessions: ids)))
        } else {
            for index in sessions.indices where ids.contains(sessions[index].id) {
                sessions[index].group = nil
                changes.append(.sessionChanged(sessions[index]))
            }
        }
        return Answer(changes: changes, reply: done(request.request), ended: request.endsSessions ? ids : [])
    }

    private mutating func move(_ request: MoveSession) throws -> Answer {
        let session = try index(ofSession: request.session)
        let target = try index(ofProject: request.project)
        guard request.group == nil || projects[target].group(request.group) != nil else {
            throw Refusal.noGroup
        }
        let moved = ProjectItem.session(request.session)
        let source = try index(ofProject: sessions[session].project)
        setOrder(items(of: source).filter { $0 != moved }, ofProjectAt: source)

        var items = items(of: target)
        let before = request.beforeGroup.map(ProjectItem.group) ?? request.before.map(ProjectItem.session)
        let place = before.flatMap(items.firstIndex) ?? end(of: request.group, in: items)
        items.insert(moved, at: place)
        setOrder(items, ofProjectAt: target)
        sessions[session].project = request.project
        sessions[session].group = request.group

        var changes = [LinkMessage.projectChanged(projects[target]), .sessionChanged(sessions[session])]
        if source != target {
            changes.append(.projectChanged(projects[source]))
        }
        return Answer(changes: changes, reply: done(request.request))
    }

    private func end(of group: UUID?, in items: [ProjectItem]) -> Int {
        guard let group else {
            return items.count
        }
        let members = members(of: group)
        return (items.lastIndex(where: members.contains) ?? items.firstIndex(of: .group(group))).map { $0 + 1 } ?? items.count
    }

    // MARK: - Sessions

    private mutating func start(_ request: StartSession) throws -> Answer {
        let project = try index(ofProject: request.project)
        let isATerminal = request.program == .terminal
        let session = SessionSummary(
            id: .random(),
            project: request.project,
            program: request.program,
            command: [],
            folder: projects[project].folder,
            name: nil,
            earlierNames: [],
            programCanChangeTheName: true,
            startedAt: .now,
            endedAt: nil,
            exitCode: nil,
            windows: 0,
            tool: isATerminal ? nil : request.tool ?? Self.claudeCode,
            group: projects[project].group(request.group)?.id
        )
        sessions.append(session)
        var items = items(of: project)
        items.insert(.session(session.id), at: end(of: session.group, in: items))
        setOrder(items, ofProjectAt: project)
        return Answer(
            changes: [.sessionChanged(session), .projectChanged(projects[project])],
            reply: .done(LinkDone(request: request.request, session: session.id)),
            started: Started(session: session, text: request.text)
        )
    }

    // The new session takes the place of the ended one. Portal hears of the new one first, so it
    // shows that one in the place of the ended one.
    private mutating func continueSession(_ request: ContinueSession) throws -> Answer {
        let index = try index(ofSession: request.session)
        var session = sessions[index]
        session.id = .random()
        session.startedAt = .now
        session.endedAt = nil
        session.exitCode = nil
        session.endedOnRequest = nil
        session.windows = 0
        session.activity = .done
        session.canContinue = nil
        session.continues = request.session
        sessions[index] = session

        let project = try self.index(ofProject: session.project)
        setOrder(items(of: project).map { $0 == .session(request.session) ? .session(session.id) : $0 }, ofProjectAt: project)
        return Answer(
            changes: [.sessionChanged(session), .projectChanged(projects[project]), .removed(LinkRemoval(sessions: [request.session]))],
            reply: .done(LinkDone(request: request.request, session: session.id)),
            started: Started(session: session, continuesAnEarlierSession: true)
        )
    }

    private mutating func remove(_ id: SessionID, request: Int) throws -> Answer {
        let session = sessions[try index(ofSession: id)]
        sessions.removeAll { $0.id == id }
        let project = try index(ofProject: session.project)
        setOrder(items(of: project).filter { $0 != .session(id) }, ofProjectAt: project)
        return Answer(changes: [.removed(LinkRemoval(sessions: [id]))], reply: done(request), ended: [id])
    }

    // MARK: - The look and the files

    // The look of the terminal in the drawings.
    private static let look = [
        "font-family = Inconsolata",
        "background = #000000",
        "foreground = #FFFFFF",
        "palette = 2=#4EBA65",
        "palette = 5=#B1B9F9",
        "palette = 8=#999999",
        "adjust-cell-height = 35%",
        "cursor-style = bar",
        "window-padding-x = 12",
        "window-padding-y = 10",
    ]

    private func folders(_ request: FolderRequest) -> Answer {
        let path = request.path ?? Self.home
        let names = path == Self.home ? ["Desktop", "Documents", "Downloads"] + SampleProjects.all.map(\.name) : []
        return Answer(reply: .folders(LinkFolders(request: request.request, path: path, home: Self.home, folders: names.sorted())))
    }

    // Nothing keeps the bytes. The session gets a path, as it does from a real Haven.
    private func store(_ request: StoreFile) -> Answer {
        guard request.isLast, request.isStopped != true else {
            return Answer(reply: done(request.request))
        }
        let name = PlainText.name(request.name, longest: 100).replacingOccurrences(of: "/", with: "-")
        return Answer(reply: .done(LinkDone(request: request.request, path: "\(Self.home)/Files/\(name)")))
    }

    private func read(_ request: ReadFile) throws -> Answer {
        guard let file = DemoFile.all.first(where: { request.path == $0.path || request.path.hasSuffix("/\($0.path)") }) else {
            throw Refusal.noFile
        }
        let bytes = Data(file.text.utf8)
        return Answer(reply: .filePiece(LinkFilePiece(
            request: request.request,
            name: URL(filePath: file.path).lastPathComponent,
            size: bytes.count,
            version: "1",
            bytes: request.offset == 0 ? bytes : Data(),
            isLast: true,
            path: request.path
        )))
    }
}
