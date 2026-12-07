import Foundation
import HavenClient
import HavenCore
import HavenLink
import HavenWire
import Observation

// The sheets of the window. A question is a sheet too, as in the designs.
enum PortalSheet: Identifiable {
    case newSession(project: UUID?)
    case addProject
    case renameProject(Project)
    case renameSession(SessionSummary)
    case removeProject(Project)
    // The second question, when sessions of the project are active.
    case endActiveSessions(Project, [SessionSummary])
    case endSession(SessionSummary)

    var id: String {
        switch self {
        case .newSession: "new-session"
        case .addProject: "add-project"
        case .renameProject(let project): "rename-project-\(project.id)"
        case .renameSession(let session): "rename-session-\(session.id)"
        case .removeProject(let project): "remove-\(project.id)"
        case .endActiveSessions(let project, _): "end-active-\(project.id)"
        case .endSession(let session): "end-\(session.id)"
        }
    }
}

// The state of the window of Portal: the connection to Haven, the projects and sessions, the
// session that the user looks at, and the open sheet or question.
@Observable
final class PortalModel {
    private static let selectionKey = "selectedSession"
    private static let collapsedKey = "collapsedProjects"
    private static let textSizeKey = "textSize"
    private static let configTextSizeKey = "configTextSize"
    static let fallbackSize = TerminalSize(columns: 120, rows: 40)

    private(set) var status = HavenConnection.Status.connecting
    private(set) var snapshot = HavenSnapshot()
    private(set) var havenName = "Haven"
    // One more for each new connection to Haven. A terminal view opens its session again after
    // a lost connection.
    private(set) var connectionCount = 0
    // The config file for the engine. Haven sends the lines. The last file stays for a start
    // without Haven.
    private(set) var engineConfig: String? = EngineConfig.existingFile()
    // One more for each new content of the config file. The path of the file stays the same. So
    // a terminal view opens its session again when this number changes.
    private(set) var engineConfigCount = 0

    var sheet: PortalSheet?
    var problem: String?
    // The size of the last terminal view. A new session starts with it.
    var lastTerminalSize: TerminalSize?
    // The sessions that Cmd+W ends or closes now. A second Cmd+W for such a session does nothing.
    private var sessionsThatClose: Set<SessionID> = []
    // The session of a link that arrived before the sessions.
    private var sessionOfTheLink: SessionID?

    var selection: SessionID? {
        didSet {
            UserDefaults.standard.set(selection?.rawValue, forKey: Self.selectionKey)
        }
    }

    var collapsedProjects: Set<UUID> {
        didSet {
            UserDefaults.standard.set(collapsedProjects.map(\.uuidString), forKey: Self.collapsedKey)
        }
    }

    // The text size of each terminal on this device. Cmd+Plus and Cmd+Minus change it.
    private(set) var textSize: TerminalTextSize {
        didSet {
            UserDefaults.standard.set(textSize.chosen, forKey: Self.textSizeKey)
            UserDefaults.standard.set(textSize.ofTheConfig, forKey: Self.configTextSizeKey)
        }
    }

    let connection: HavenConnection

    init() {
        textSize = TerminalTextSize(
            chosen: UserDefaults.standard.object(forKey: Self.textSizeKey) as? Float,
            ofTheConfig: UserDefaults.standard.object(forKey: Self.configTextSizeKey) as? Float
        )
        selection = UserDefaults.standard.string(forKey: Self.selectionKey).flatMap(SessionID.init)
        collapsedProjects = Set((UserDefaults.standard.stringArray(forKey: Self.collapsedKey) ?? []).compactMap(UUID.init))
        connection = HavenConnection(client: .portal, name: "Portal on this Mac")

        connection.onStatus = { [weak self] status in
            Task { @MainActor in self?.changed(status) }
        }
        connection.onChange = { [weak self] snapshot in
            Task { @MainActor in self?.changed(snapshot) }
        }
        connection.start()
    }

    var isConnected: Bool {
        if case .connected = status {
            return true
        }
        return false
    }

    var selectedSession: SessionSummary? {
        selection.flatMap(snapshot.session)
    }

    func projectName(of session: SessionSummary) -> String {
        snapshot.project(session.project)?.name ?? ""
    }

    // A folder on the Mac with Haven, with ~ for the home folder of the user.
    func shortPath(of folder: String) -> String {
        guard let home = snapshot.projects.first(where: \.isHomeFolder)?.folder else {
            return folder
        }
        if folder == home {
            return "~"
        }
        return folder.hasPrefix(home + "/") ? "~" + folder.dropFirst(home.count) : folder
    }

    // A session that left the sidebar also leaves the right side. The next session of the sidebar
    // takes its place, as the next tab does in a terminal app.
    private func changed(_ newSnapshot: HavenSnapshot) {
        let earlier = snapshot
        snapshot = newSnapshot
        havenName = newSnapshot.haven?.name ?? havenName
        sessionsThatClose = sessionsThatClose.filter(newSnapshot.listsSession)
        closeQuestionOfASessionThatEnded()
        revealSessionOfTheLink()
        guard let selection, newSnapshot.isLoaded, !newSnapshot.listsSession(selection) else {
            return
        }
        self.selection = newSnapshot.neighbor(of: selection, in: earlier, collapsed: collapsedProjects)
    }

    // The question "End session?" and the rename sheet have no use after the end of their session.
    private func closeQuestionOfASessionThatEnded() {
        switch sheet {
        case .endSession(let session), .renameSession(let session):
            if snapshot.session(session.id)?.isEnded != false {
                sheet = nil
            }
        default:
            break
        }
    }

    private func changed(_ newStatus: HavenConnection.Status) {
        status = newStatus
        guard case .connected = newStatus else {
            return
        }
        connectionCount += 1
        Task {
            await loadAppearance()
        }
    }

    private func loadAppearance() async {
        guard let lines = try? await connection.appearance(), let written = EngineConfig.write(lines: lines) else {
            return
        }
        engineConfig = written.path
        if written.isChanged {
            engineConfigCount += 1
        }
    }

    // MARK: - The keys and the text size

    func showSession(_ step: SidebarStep) {
        guard let next = snapshot.sidebarSession(step, from: selection, collapsed: collapsedProjects) else {
            return
        }
        selection = next
    }

    func terminalReported(_ size: TerminalTextSize) {
        if size != textSize {
            textSize = size
        }
    }

    // MARK: - A link from the Haven app

    // A click on a session in the menu bar panel of Haven opens this link. Portal can start
    // because of the link. Then the sessions are not there yet. The session shows when they
    // arrive.
    func open(_ link: URL) {
        guard case .session(let id) = PortalLink(link) else {
            return
        }
        guard !snapshot.isLoaded || snapshot.listsSession(id) else {
            return
        }
        selection = id
        sessionOfTheLink = id
        revealSessionOfTheLink()
    }

    // The session can be in a collapsed project. The sidebar must show the row of the chosen session.
    private func revealSessionOfTheLink() {
        guard let id = sessionOfTheLink, snapshot.isLoaded else {
            return
        }
        sessionOfTheLink = nil
        if let project = snapshot.session(id)?.project {
            collapsedProjects.remove(project)
        }
    }

    // MARK: - Actions

    // Runs a request. A failure shows its reason to the user.
    func run(_ work: @escaping () async throws -> Void) {
        Task {
            do {
                try await work()
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    func startSession(in project: UUID, program: SessionProgram) {
        let size = lastTerminalSize ?? Self.fallbackSize
        run { [self] in
            if let id = try await connection.startSession(in: project, program: program, size: size) {
                collapsedProjects.remove(project)
                selection = id
            }
        }
    }

    func addProject(name: String, folder: String) {
        run { [self] in
            _ = try await connection.addProject(name: name, folder: folder)
        }
    }

    func runningSessions(of project: Project) -> [SessionSummary] {
        snapshot.sessions.filter { $0.project == project.id && !$0.isEnded }
    }

    // The first question names the sessions that end. When sessions are active, the second
    // question takes its place.
    func confirmRemoval(of project: Project) {
        let active = snapshot.sessions.filter { $0.project == project.id && $0.isActive }
        guard !active.isEmpty else {
            sheet = nil
            remove(project)
            return
        }
        sheet = .endActiveSessions(project, active)
    }

    func remove(_ project: Project) {
        run { [self] in
            try await connection.removeProject(project.id)
        }
    }

    func end(_ session: SessionSummary) {
        run { [self] in
            try await connection.endSession(session.id)
        }
    }

    // For a session that crashed or that Haven lost.
    func close(_ session: SessionSummary) {
        run { [self] in
            try await connection.closeSession(session.id)
        }
    }

    // Cmd+W, as in a terminal app on the Mac. A terminal with only its shell ends at once. Claude
    // Code, and a terminal in which a program runs, ask first. A crashed session closes. False
    // when no session is chosen, so the window can close.
    @discardableResult
    func closeSelectedSession() -> Bool {
        guard let session = selectedSession else {
            return false
        }
        guard !sessionsThatClose.contains(session.id) else {
            return true
        }
        guard !session.isEnded else {
            closeOnce(session) { [self] in try await connection.closeSession(session.id) }
            return true
        }
        guard session.program == .terminal else {
            sheet = .endSession(session)
            return true
        }

        sessionsThatClose.insert(session.id)
        Task {
            let programRuns = (try? await connection.programRuns(in: session.id)) ?? true
            sessionsThatClose.remove(session.id)
            // The session can end during the question to Haven, and the user can open a sheet.
            guard snapshot.session(session.id)?.isEnded == false, sheet == nil else {
                return
            }
            if programRuns {
                sheet = .endSession(session)
            } else {
                closeOnce(session) { [self] in try await connection.endSession(session.id) }
            }
        }
        return true
    }

    // The session leaves the set when it leaves the sidebar, or here when the request fails.
    private func closeOnce(_ session: SessionSummary, _ request: @escaping () async throws -> Void) {
        sessionsThatClose.insert(session.id)
        run { [self] in
            do {
                try await request()
            } catch {
                sessionsThatClose.remove(session.id)
                throw error
            }
        }
    }

    // A name from the user turns the switch off. A switch that the user turns on gives the
    // session the title of its program again.
    func rename(_ session: SessionSummary, to name: String, programCanChangeTheName: Bool) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        run { [self] in
            if programCanChangeTheName {
                try await connection.allowNameChange(of: session.id, true)
                return
            }
            if !name.isEmpty, name != session.name {
                try await connection.renameSession(session.id, to: name)
                return
            }
            if session.programCanChangeTheName {
                try await connection.allowNameChange(of: session.id, false)
            }
        }
    }

    func rename(_ project: Project, to name: String) {
        run { [self] in
            try await connection.renameProject(project.id, to: name)
        }
    }
}

extension SessionSummary {
    // Phase 1 knows only this: a Claude Code session that runs is active. A terminal can be idle.
    var isActive: Bool {
        !isEnded && program == .claudeCode
    }
}
