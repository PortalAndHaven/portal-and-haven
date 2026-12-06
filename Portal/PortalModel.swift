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

    var sheet: PortalSheet?
    var problem: String?
    // The size of the last terminal view. A new session starts with it.
    var lastTerminalSize: TerminalSize?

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

    let connection: HavenConnection

    init() {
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

    // A session that Haven removed, for example with its project, is not chosen anymore.
    private func changed(_ newSnapshot: HavenSnapshot) {
        snapshot = newSnapshot
        if let selection, newSnapshot.isLoaded, newSnapshot.session(selection) == nil {
            self.selection = nil
        }
    }

    private func changed(_ newStatus: HavenConnection.Status) {
        status = newStatus
        guard case .connected(let haven) = newStatus else {
            return
        }
        havenName = haven.name
        connectionCount += 1
        Task {
            await loadAppearance()
        }
    }

    private func loadAppearance() async {
        guard let lines = try? await connection.appearance() else {
            return
        }
        engineConfig = EngineConfig.write(lines: lines) ?? engineConfig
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
    // The name in the list. A session without a name shows its program.
    var displayName: String {
        name ?? programName
    }

    var programName: String {
        switch program {
        case .terminal: "Terminal"
        case .claudeCode: "Claude Code"
        case .other: command.first.map { URL(filePath: $0).lastPathComponent } ?? "Terminal"
        }
    }

    // Phase 1 knows only this: a Claude Code session that runs is active. A terminal can be idle.
    var isActive: Bool {
        !isEnded && program == .claudeCode
    }
}
