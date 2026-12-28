import Foundation
import HavenCore
import HavenLink
import HavenWire

// What a client knows of one Haven: its name, the projects and the sessions. It follows the
// messages of the daemon. Portal and the Haven app show it. So it is public.
public struct HavenSnapshot: Equatable, Sendable {
    // Nil until the first connection to the Haven.
    public private(set) var haven: HavenInfo?
    // Nil until the first connection. Also nil for a Haven that does not tell its kind of Mac.
    public private(set) var macKind: MacKind?
    // False until the first connection, and for a Haven of before the notes for the devices.
    public private(set) var havenMakesNotes = false
    // The setting "Colors and font" of the Haven. Nil until the first connection, and for a Haven
    // of before the themes of Portal. Such a Haven closes the connection at a request to change it.
    public private(set) var colorsAndFont: ColorsAndFont?
    // The build of the background program of the Haven. Nil until the first connection, for a
    // client on a different device and for a Haven of before this value.
    public private(set) var havenBuild: String?
    // False until the first connection, and for a Haven of before the files. Such a Haven closes
    // the connection at the message for a file.
    public private(set) var takesFiles = false
    // The same for the message that asks for a file.
    public private(set) var givesFiles = false
    // The same for the message that changes the order of the projects.
    public private(set) var ordersProjects = false
    // The same for the messages about sharing. Always false for a person with whom somebody shares.
    public private(set) var sharesSessions = false
    // True when the Haven is of a different person, who shares a session with this user. The user can then
    // only look.
    public private(set) var isForAPerson = false
    // What the user shares from this Haven, and with whom.
    public private(set) var sharing = Sharing()
    public private(set) var projects: [Project] = []
    public private(set) var sessions: [SessionSummary] = []
    public private(set) var devices: [Device] = []
    // Where the Haven listens for the devices. Only Portal on a device gets this.
    public private(set) var addresses: [HavenAddress] = []
    // The name of the Mac on the local network. Only Portal on a device gets this.
    public private(set) var localName: String?
    public private(set) var port: UInt16?
    // The id of this device in `devices`. Nil for a client on the Mac with Haven.
    public private(set) var ownDevice: UUID?
    // The network connections of the Mac with Haven. Only a client on that Mac gets them.
    public private(set) var networks: [HavenNetwork] = []
    // Portal on the Mac with Haven. Only the Haven app gets it, from a Haven that tells it.
    public private(set) var localPortal: LocalPortal?
    // Those since the start of the background program of Haven. Only the Haven app gets them.
    public private(set) var blockedDevices: [BlockedDevice] = []
    // The templates of the user. Nil until the first `state`, and from a Haven of before the
    // templates. Portal then shows only the two fixed templates.
    public private(set) var templates: TemplateList?
    // How the Mac with Haven stays awake. Nil until the first `state`, and from a Haven of before
    // this value.
    public private(set) var awake: AwakeState?
    // One more for each `state`. Haven sends one at the start of each connection. So a new number
    // means that the sessions are those of a new connection.
    public private(set) var loadCount = 0

    // False until the first `state` arrives.
    public var isLoaded: Bool {
        loadCount > 0
    }

    // The names of this Haven that a crash report must not hold.
    public var privateNames: Set<String> {
        var names = Set(projects.flatMap(\.privateNames))
        names.formUnion(sessions.flatMap(\.privateNames))
        names.formUnion(devices.map(\.name))
        names.formUnion(blockedDevices.map(\.name))
        names.formUnion(sharing.people.map(\.name))
        names.formUnion(templates?.templates.map(\.name) ?? [])
        if let haven {
            names.insert(haven.name)
        }
        if let localName {
            names.insert(localName)
        }
        return names
    }

    private static let mostSharedSessions = 100

    // `isForAPerson` is what this device knows itself. The Haven can only add it and never take it back.
    public init(isForAPerson: Bool = false) {
        self.isForAPerson = isForAPerson
    }

    // True when the message changed the snapshot.
    @discardableResult
    public mutating func apply(_ message: LinkMessage) -> Bool {
        let isKnown = take(message)
        if isForAPerson {
            keepOnlyWhatIsShared()
        }
        return isKnown
    }

    // The Haven of a different person sends only the shared sessions. A changed one can send anything. So
    // nothing else of it stays here, and the screen shows no more than this.
    private mutating func keepOnlyWhatIsShared() {
        var known: Set<SessionID> = []
        sessions = sessions.filter { known.insert($0.id).inserted }.prefix(Self.mostSharedSessions).map(\.forAPerson)
        projects = isLoaded ? [.sharedSessions(by: haven?.name ?? "")] : []
        addresses = addresses.thatAnotherPersonCanHave
        devices = []
        networks = []
        localPortal = nil
        blockedDevices = []
        sharing = Sharing()
        templates = nil
        awake = nil
        colorsAndFont = nil
        havenBuild = nil
        havenMakesNotes = false
        takesFiles = false
        givesFiles = false
        ordersProjects = false
        sharesSessions = false
    }

    // Each Haven gives its own name, and Portal shows it next to the names of the other ones.
    static func withACleanName(_ haven: HavenInfo) -> HavenInfo {
        HavenInfo(id: haven.id, name: PlainText.name(haven.name, longest: HavenInfo.longestName))
    }

    private mutating func take(_ message: LinkMessage) -> Bool {
        switch message {
        case .welcome(let welcome):
            haven = Self.withACleanName(welcome.haven)
            macKind = welcome.macKind
            havenMakesNotes = welcome.makesNotes == true
            colorsAndFont = welcome.colorsAndFont
            havenBuild = welcome.build
            takesFiles = welcome.takesFiles == true
            givesFiles = welcome.givesFiles == true
            ordersProjects = welcome.ordersProjects == true
            isForAPerson = isForAPerson || welcome.isForAPerson == true
            sharesSessions = welcome.sharesSessions == true
            addresses = welcome.addresses
            localName = welcome.localName
            port = welcome.port
            ownDevice = welcome.device
        case .havenChanged(let changed):
            haven = Self.withACleanName(changed)
        case .state(let state):
            projects = state.projects
            sessions = state.sessions
            devices = state.devices
            networks = state.networks
            localPortal = state.localPortal
            blockedDevices = state.blockedDevices ?? []
            sharing = state.sharing ?? Sharing()
            templates = state.templates
            awake = state.awake
            loadCount += 1
        case .awakeChanged(let changed):
            awake = changed
        case .templatesChanged(let changed):
            templates = changed
        case .colorsAndFontChanged(let changed):
            colorsAndFont = changed.colorsAndFont
        case .networksChanged(let changed):
            networks = changed
        case .localPortalChanged(let changed):
            localPortal = changed
        case .sharingChanged(let changed):
            sharing = changed
        case .deviceChanged(let device):
            if let index = devices.firstIndex(where: { $0.id == device.id }) {
                devices[index] = device
            } else {
                devices.append(device)
            }
        case .projectChanged(let project):
            if let index = projects.firstIndex(where: { $0.id == project.id }) {
                projects[index] = project
            } else {
                projects.append(project)
            }
        case .projectOrderChanged(let changed):
            projects = projects.inOrder(of: changed.projects, by: \.id)
        case .sessionChanged(let session):
            if let index = sessions.firstIndex(where: { $0.id == session.id }) {
                sessions[index] = session
            } else {
                sessions.append(session)
            }
        case .removed(let removal):
            projects.removeAll { removal.projects.contains($0.id) }
            sessions.removeAll { removal.sessions.contains($0.id) || removal.projects.contains($0.project) }
            devices.removeAll { removal.devices.contains($0.id) }
        default:
            return false
        }
        return true
    }

    public func session(_ id: SessionID) -> SessionSummary? {
        sessions.first { $0.id == id }
    }

    public func project(_ id: UUID) -> Project? {
        projects.first { $0.id == id }
    }

    public func template(_ id: UUID) -> Template? {
        templates?.templates.first { $0.id == id }
    }

    // True when the Haven keeps groups. A Haven of before the groups closes the connection at a
    // request about a group.
    public var knowsGroups: Bool {
        projects.contains { $0.groups != nil }
    }

    // True when the Haven keeps one order for the groups and the sessions of a project. A Haven
    // of before the one order closes the connection at a request to move a group.
    public var keepsOneOrder: Bool {
        projects.contains { $0.listOrder != nil }
    }

    // The top level of a project in the one order of the lists: its groups, and the sessions
    // directly in it that the sidebar shows. For a Haven of before the one order, the groups come
    // first and then the sessions.
    public func topLevel(of project: UUID) -> [TopLevelItem] {
        let value = self.project(project)
        let order = ProjectOrder(value)
        let groups = (value?.groups ?? []).map { (item: TopLevelItem.group($0), place: order.place(ofGroup: $0.id)) }
        let sessions = sessions
            .filter { $0.project == project && $0.isInSidebar && value?.group($0.group) == nil }
            .map { (item: TopLevelItem.session($0), place: order.place(ofSession: $0.id, startedAt: $0.startedAt)) }
        return (groups + sessions).sorted { $0.place < $1.place }.map(\.item)
    }

    // The groups of a project in the one order of the lists, for a menu or a field that lists
    // only the groups. So a group that the user moved has the same place there as in a list.
    public func groups(of project: UUID) -> [ProjectGroup] {
        topLevel(of: project).compactMap(\.group)
    }

    // The group of a session. Nil for a session directly in its project, also when its group is gone.
    public func group(of session: SessionSummary) -> ProjectGroup? {
        project(session.project)?.group(session.group)
    }

    // The sessions that the sidebar shows for a project: each session that runs, and each session
    // that crashed or that Haven lost until the user closes it. They come in the one order of the
    // lists, from top to bottom: the sessions of a group are at the place of their group.
    public func listedSessions(of project: UUID) -> [SessionSummary] {
        inListOrder(sessions.filter { $0.project == project && $0.isInSidebar }, of: project)
    }

    // The sessions of one place of a project: a group, or the project itself with nil.
    public func listedSessions(of project: UUID, group: UUID?) -> [SessionSummary] {
        let value = self.project(project)
        return listedSessions(of: project).filter { value?.group($0.group)?.id == group }
    }

    // Sessions of one project in the order of the lists, from top to bottom. For a Haven of
    // before the one order, the sessions of the groups come first, group by group.
    public func inListOrder(_ items: [SessionSummary], of project: UUID) -> [SessionSummary] {
        let value = self.project(project)
        let order = ProjectOrder(value)
        return items
            .map { session in
                let own = order.place(ofSession: session.id, startedAt: session.startedAt)
                let row = value?.group(session.group).map { order.place(ofGroup: $0.id) } ?? own
                return (session: session, row: row, own: own)
            }
            .sorted { ($0.row, $0.own) < ($1.row, $1.own) }
            .map(\.session)
    }

    // The rows that the sidebar shows below the row of a project, from top to bottom: the top
    // level in the one order, and the sessions of each group below their group. A collapsed
    // project shows no row, and a collapsed group shows no session. A search shows each session
    // that it finds, also in a collapsed place, and only the groups with such a session.
    public func rows(of project: UUID, collapsed: Set<UUID> = [], matching search: SessionSearch = SessionSearch("")) -> [ListedRow] {
        guard !search.isEmpty || !collapsed.contains(project) else {
            return []
        }
        let value = self.project(project)
        let order = ProjectOrder(value)
        let found = listedSessions(of: project, matching: search)
        let groups = (value?.groups ?? [])
            .filter { group in search.isEmpty || found.contains { $0.group == group.id } }
            .map { (row: ListedRow.group($0), place: order.place(ofGroup: $0.id)) }
        let sessions = found
            .filter { value?.group($0.group) == nil }
            .map { (row: ListedRow.session($0, group: nil), place: order.place(ofSession: $0.id, startedAt: $0.startedAt)) }
        return (groups + sessions).sorted { $0.place < $1.place }.flatMap { item -> [ListedRow] in
            guard case .group(let group) = item.row, !search.isEmpty || !collapsed.contains(group.id) else {
                return [item.row]
            }
            return [item.row] + found.filter { $0.group == group.id }.map { .session($0, group: group.id) }
        }
    }

    // The user ended these sessions, and their programs still stop. Claude Code needs up to 3 seconds
    // for that. The lists do not wait for it. A session that ended is not one of them anymore.
    public func without(sessionsThatStop stopping: Set<SessionID>) -> HavenSnapshot {
        guard !stopping.isEmpty else {
            return self
        }
        var result = self
        result.sessions.removeAll { stopping.contains($0.id) && !$0.isEnded }
        return result
    }

    // The snapshot with no title of a program, to compare all the other data. A title also puts
    // the title before it in the earlier names.
    var withoutTitles: HavenSnapshot {
        var result = self
        for index in result.sessions.indices {
            result.sessions[index].name = nil
            result.sessions[index].earlierNames = []
        }
        return result
    }

    public func listsSession(_ id: SessionID) -> Bool {
        session(id)?.isInSidebar ?? false
    }

    // The session that opened the conversation of an ended session again. Haven sends it before
    // it removes the ended session. So a view of the ended session can go to this one.
    public func sessionThatContinues(_ ended: SessionID) -> SessionSummary? {
        sessions.first { $0.continues == ended && $0.isInSidebar }
    }

    // The sessions of the sidebar from top to bottom. A collapsed project or group shows no sessions.
    public func sidebarSessions(collapsed: Set<UUID> = []) -> [SessionID] {
        projects.flatMap { rows(of: $0.id, collapsed: collapsed).compactMap(\.session?.id) }
    }

    // Haven does not tell since when a session waits for the user. So the order is that of the
    // sidebar.
    public var sessionsThatNeedTheUser: [SessionSummary] {
        projects
            .flatMap { listedSessions(of: $0.id) }
            .filter(\.needsTheUser)
    }

    // The session one row below or above the chosen session. After the last row comes the first
    // row, as with the tabs of a terminal app. Without a chosen session that the sidebar shows, it
    // is the first or the last row. Nil when the sidebar shows no session.
    public func sidebarSession(_ step: SidebarStep, from current: SessionID?, collapsed: Set<UUID> = []) -> SessionID? {
        let rows = sidebarSessions(collapsed: collapsed)
        guard let index = current.flatMap(rows.firstIndex) else {
            return step == .next ? rows.first : rows.last
        }
        let distance = step == .next ? 1 : rows.count - 1
        return rows[(index + distance) % rows.count]
    }

    // The session to show after a session left the sidebar: the next one below it, or else the
    // nearest one above it. The session that left can be in a collapsed project, but the next one
    // must be visible. A session of `closing` leaves too in a moment, so it is no next session. Nil
    // when no other session is left.
    public func neighbor(of leaving: SessionID, in earlier: HavenSnapshot, collapsed: Set<UUID> = [], closing: Set<SessionID> = []) -> SessionID? {
        let before = earlier.sidebarSessions()
        let remaining = Set(sidebarSessions(collapsed: collapsed)).subtracting(closing)
        guard let index = before.firstIndex(of: leaving) else {
            return nil
        }
        let below = before[(index + 1)...].first { remaining.contains($0) }
        let above = before[..<index].last { remaining.contains($0) }
        return below ?? above
    }
}

public enum SidebarStep: Sendable {
    case next
    case previous
}

// One row of the top level of a project: a group, or a session directly in the project.
public enum TopLevelItem: Equatable, Sendable, Identifiable {
    case group(ProjectGroup)
    case session(SessionSummary)

    public var id: ProjectItem {
        switch self {
        case .group(let group): .group(group.id)
        case .session(let session): .session(session.id)
        }
    }

    public var group: ProjectGroup? {
        if case .group(let group) = self {
            return group
        }
        return nil
    }
}

// One row below the row of a project in a list: a group, or a session. A session below the row of
// its group has the id of that group.
public enum ListedRow: Equatable, Sendable, Identifiable {
    case group(ProjectGroup)
    case session(SessionSummary, group: UUID?)

    public var id: ProjectItem {
        switch self {
        case .group(let group): .group(group.id)
        case .session(let session, _): .session(session.id)
        }
    }

    public var session: SessionSummary? {
        if case .session(let session, _) = self {
            return session
        }
        return nil
    }

    // The group or the session with no group that this row belongs to.
    public var topLevelItem: ProjectItem {
        if case .session(_, let group?) = self {
            return .group(group)
        }
        return id
    }
}

// The rows of a sidebar with more than one Haven: the sessions of each Haven below each other,
// in the order of the Havens. A step goes from the last row of a Haven to the first row of the
// next Haven.
public struct SidebarRows<Haven: Hashable> {
    public struct Row: Hashable {
        public let haven: Haven
        public let session: SessionID

        public init(haven: Haven, session: SessionID) {
            self.haven = haven
            self.session = session
        }
    }

    public let rows: [Row]

    // The sessions that the sidebar shows for each Haven, from top to bottom.
    public init(_ havens: [(haven: Haven, sessions: [SessionID])]) {
        rows = havens.flatMap { part in part.sessions.map { Row(haven: part.haven, session: $0) } }
    }

    // The same rule as `HavenSnapshot.sidebarSession`, over each Haven.
    public func row(_ step: SidebarStep, from current: Row?) -> Row? {
        guard let index = current.flatMap(rows.firstIndex) else {
            return step == .next ? rows.first : rows.last
        }
        let distance = step == .next ? 1 : rows.count - 1
        return rows[(index + distance) % rows.count]
    }
}
