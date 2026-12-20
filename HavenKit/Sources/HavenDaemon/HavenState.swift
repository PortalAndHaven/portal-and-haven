import Foundation
import HavenCore
import HavenLink
import HavenNoise

enum StateError: Error, Equatable, CustomStringConvertible {
    case emptyName
    case emptyHavenName
    case folderNotFound(String)
    case folderNotReadable(String)
    case projectNotFound
    case homeFolderStays
    case sessionNotFound
    case deviceNotFound
    case emptyGroupName
    case groupNotFound

    var description: String {
        switch self {
        case .emptyGroupName: "A group needs a name."
        case .groupNotFound: "This group no longer exists."
        case .emptyName: "A project needs a name."
        case .emptyHavenName: "Haven needs a name."
        case .folderNotFound(let folder): "The folder \(folder) doesn't exist."
        case .folderNotReadable(let folder): "Haven doesn't have permission to read the folder \(folder)."
        case .projectNotFound: "This project no longer exists."
        case .homeFolderStays: "The Home folder project can't be removed."
        case .sessionNotFound: "This session no longer exists."
        case .deviceNotFound: "This device is no longer paired with this Haven."
        }
    }
}

// Everything that the daemon keeps between two starts, except the ended sessions. The order of
// the projects is the order in the list.
struct HavenState: Codable, Equatable {
    static let currentVersion = 4
    static let homeFolderName = "Home folder"

    var version = currentVersion
    var haven: HavenInfo
    var settings = HavenSettings()
    var projects: [Project]
    var sessions: [StoredSession] = []
    var devices: [StoredDevice] = []
    // On: the user removed Portal on the Mac with Haven from the devices.
    var blocksLocalPortal = false
    // The templates that the user made in Portal.
    var templates = TemplateList()
    // The setting "Colors and font" of Portal for this Haven.
    var colorsAndFont = ColorsAndFont.fromHaven

    init(havenName: String, homeFolder: String) {
        haven = HavenInfo(id: UUID(), name: havenName)
        projects = [Project(id: UUID(), name: Self.homeFolderName, folder: Self.clean(homeFolder), isHomeFolder: true, groups: [], sessionOrder: [])]
    }

    // A file of an older version has no settings, no devices, no templates, no groups and no
    // colors and font. It gets the settings of a new Haven. It accepts Portal on the Mac. A
    // project of such a file gets an empty list of groups, so each client sees that this Haven
    // knows the groups.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decode(Int.self, forKey: .version)
        haven = try values.decode(HavenInfo.self, forKey: .haven)
        settings = try values.decodeIfPresent(HavenSettings.self, forKey: .settings) ?? HavenSettings()
        projects = try values.decode([Project].self, forKey: .projects).map { project in
            var project = project
            project.groups = project.groups ?? []
            project.sessionOrder = project.sessionOrder ?? []
            return project
        }
        sessions = try values.decode([StoredSession].self, forKey: .sessions)
        devices = try values.decodeIfPresent([StoredDevice].self, forKey: .devices) ?? []
        blocksLocalPortal = try values.decodeIfPresent(Bool.self, forKey: .blocksLocalPortal) ?? false
        templates = try values.decodeIfPresent(TemplateList.self, forKey: .templates) ?? TemplateList()
        colorsAndFont = try values.decodeIfPresent(ColorsAndFont.self, forKey: .colorsAndFont) ?? .fromHaven
    }

    var homeFolderProject: Project {
        projects.first { $0.isHomeFolder } ?? projects[0]
    }

    // MARK: - The Haven

    mutating func renameHaven(to name: String) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw StateError.emptyHavenName
        }
        haven.name = String(name.prefix(HavenInfo.longestName))
    }

    // MARK: - Projects

    @discardableResult
    mutating func addProject(name: String, folder: String, folderExists: (String) -> Bool = HavenState.isFolder) throws -> Project {
        let name = try Self.checked(name)
        let folder = Self.clean(folder)
        guard folderExists(folder) else {
            throw StateError.folderNotFound(folder)
        }

        let project = Project(id: UUID(), name: name, folder: folder, groups: [], sessionOrder: [])
        projects.append(project)
        return project
    }

    mutating func renameProject(_ id: UUID, to name: String) throws {
        let name = try Self.checked(name)
        guard let index = projects.firstIndex(where: { $0.id == id }) else {
            throw StateError.projectNotFound
        }
        projects[index].name = name
    }

    // Gives the sessions of the project. The caller ends them, because a removed project must not
    // keep a session.
    mutating func removeProject(_ id: UUID) throws -> [StoredSession] {
        guard let project = projects.first(where: { $0.id == id }) else {
            throw StateError.projectNotFound
        }
        guard !project.isHomeFolder else {
            throw StateError.homeFolderStays
        }

        projects.removeAll { $0.id == id }
        templates.forgetProject(id)
        return sessions.filter { $0.project == id }
    }

    // MARK: - Groups

    @discardableResult
    mutating func addGroup(to project: UUID, name: String) throws -> ProjectGroup {
        let name = try Self.checkedGroupName(name)
        guard let index = projects.firstIndex(where: { $0.id == project }) else {
            throw StateError.projectNotFound
        }

        let group = ProjectGroup(id: UUID(), name: name)
        projects[index].groups = (projects[index].groups ?? []) + [group]
        return group
    }

    // Gives the project of the group.
    @discardableResult
    mutating func renameGroup(_ id: UUID, to name: String) throws -> UUID {
        let name = try Self.checkedGroupName(name)
        let (projectIndex, groupIndex) = try place(ofGroup: id)
        projects[projectIndex].groups?[groupIndex].name = name
        return projects[projectIndex].id
    }

    // The sessions of the group stay in its project, in their order. Gives the project and the
    // sessions that left the group. A template with the group starts in the project from now on.
    mutating func removeGroup(_ id: UUID) throws -> (project: UUID, sessions: [SessionID]) {
        let (projectIndex, groupIndex) = try place(ofGroup: id)
        projects[projectIndex].groups?.remove(at: groupIndex)
        templates.forgetGroup(id)

        var left: [SessionID] = []
        for index in sessions.indices where sessions[index].group == id {
            sessions[index].group = nil
            left.append(sessions[index].id)
        }
        return (projects[projectIndex].id, left)
    }

    func group(_ id: UUID?, in project: UUID) -> ProjectGroup? {
        projects.first { $0.id == project }?.group(id)
    }

    private func place(ofGroup id: UUID) throws -> (project: Int, group: Int) {
        for (projectIndex, project) in projects.enumerated() {
            if let groupIndex = project.groups?.firstIndex(where: { $0.id == id }) {
                return (projectIndex, groupIndex)
            }
        }
        throw StateError.groupNotFound
    }

    // MARK: - The order of the sessions

    // Puts a session into a project of this Haven, into a group of that project or directly into
    // it, before the session `before` of that place or at its end. `ended` are the ended sessions
    // that the lists still show, so they keep their place. The session can be one of them: the
    // history then needs its new project and group from the caller. Gives the projects whose
    // order changed.
    mutating func moveSession(_ id: SessionID, to project: UUID, group: UUID?, before: SessionID?, ended: [StoredSession] = []) throws -> [UUID] {
        let listed = sessions + ended.filter { ended in !sessions.contains { $0.id == ended.id } }
        guard var moved = listed.first(where: { $0.id == id }) else {
            throw StateError.sessionNotFound
        }
        let targetIndex = try index(ofPlace: project, group: group)

        let source = moved.project
        let others = listed.filter { $0.id != id }

        var sequence = orderedSessions(of: project, in: others)
        let target = projects[targetIndex]
        let place = { (session: StoredSession) in target.group(session.group)?.id == group }
        let position: Int
        if let before, let index = sequence.firstIndex(where: { $0.id == before }), place(sequence[index]) {
            position = index
        } else if let last = sequence.lastIndex(where: place) {
            position = last + 1
        } else {
            position = sequence.count
        }

        moved.project = project
        moved.group = group
        if let sessionIndex = sessions.firstIndex(where: { $0.id == id }) {
            sessions[sessionIndex] = moved
        }
        sequence.insert(moved, at: position)
        projects[targetIndex].sessionOrder = sequence.map(\.id)

        guard source != project, let sourceIndex = projects.firstIndex(where: { $0.id == source }) else {
            return [project]
        }
        projects[sourceIndex].sessionOrder = orderedSessions(of: source, in: others).map(\.id)
        return [source, project]
    }

    // The place of a move: a project of this Haven, and a group of that project or no group.
    @discardableResult
    func index(ofPlace project: UUID, group: UUID?) throws -> Int {
        guard let index = projects.firstIndex(where: { $0.id == project }) else {
            throw StateError.projectNotFound
        }
        guard group == nil || projects[index].group(group) != nil else {
            throw StateError.groupNotFound
        }
        return index
    }

    // The sessions of a project in the order of the lists, for each place of the project together.
    func orderedSessions(of project: UUID, in listed: [StoredSession]) -> [StoredSession] {
        SessionOrder.sorted(
            listed.filter { $0.project == project },
            by: projects.first { $0.id == project }?.sessionOrder,
            id: \.id,
            startedAt: \.startedAt
        )
    }

    // A session that the lists no longer show leaves the order of its project.
    mutating func forgetOrder(of id: SessionID) {
        for index in projects.indices {
            projects[index].sessionOrder?.removeAll { $0 == id }
        }
    }

    // MARK: - Templates

    // A template can name a project or a group that a different device removed a moment before.
    // Such a template asks for the project at the start, or starts directly in its project.
    mutating func saveTemplate(_ template: Template) throws {
        var template = template
        if let project = template.project, !projects.contains(where: { $0.id == project }) {
            template.project = nil
        }
        if let project = template.project, group(template.group, in: project) == nil {
            template.group = nil
        }
        try templates.save(template)
    }

    // A session from the haven tool goes to the project with the deepest folder that contains the
    // folder of the session. When no project fits, it goes to the project for the home folder.
    // Two projects can have the same folder. Then the first of them in the list gets the session.
    func project(forFolder folder: String) -> Project {
        let folder = Self.clean(folder)
        let fits = projects.filter { folder == $0.folder || folder.hasPrefix($0.folder == "/" ? "/" : "\($0.folder)/") }
        return fits.max { $0.folder.count < $1.folder.count } ?? homeFolderProject
    }

    // Where a new session from the haven tool goes. `before` applies only with `nextTo`.
    struct ToolSessionPlace: Equatable {
        var project: UUID
        var group: UUID?
        var nextTo: SessionID?
        var before: SessionID?
    }

    // With `nextTo` the new session goes next to that session: in its project and its group,
    // directly after it. Sessions that started next to the same session keep the order of their
    // start. So the new one goes after each session that follows that session directly and that
    // started next to it, or next to a session that started next to it. `ended` are the ended
    // sessions that the lists still show.
    // The folder of the new session gives its project when there is no `nextTo` or when that
    // session does not run in this Haven. The session then goes to the end.
    func place(ofAToolSessionIn folder: String, nextTo: SessionID?, ended: [StoredSession] = []) -> ToolSessionPlace {
        guard
            let nextTo,
            let neighbor = sessions.first(where: { $0.id == nextTo }),
            let project = projects.first(where: { $0.id == neighbor.project })
        else {
            return ToolSessionPlace(project: project(forFolder: folder).id)
        }

        let group = project.group(neighbor.group)?.id
        let listed = sessions + ended.filter { ended in !sessions.contains { $0.id == ended.id } }
        let startedNextTo = Dictionary(listed.map { ($0.id, $0.nextTo) }) { first, _ in first }
        let afterTheNeighbor = orderedSessions(of: project.id, in: listed)
            .filter { project.group($0.group)?.id == group }
            .drop { $0.id != nextTo }
            .dropFirst()
        let before = afterTheNeighbor.first { !Self.session($0.id, belongsTo: nextTo, in: startedNextTo) }?.id
        return ToolSessionPlace(project: project.id, group: group, nextTo: nextTo, before: before)
    }

    // True when the session started next to `first`, or next to a session for which this is true.
    private static func session(_ id: SessionID, belongsTo first: SessionID, in startedNextTo: [SessionID: SessionID?]) -> Bool {
        var current = id
        // A session starts next to an older session, so the row ends. The limit is for a file
        // that somebody changed by hand.
        for _ in startedNextTo {
            guard let next = startedNextTo[current] ?? nil else {
                return false
            }
            if next == first {
                return true
            }
            current = next
        }
        return false
    }

    // Adds a new session from the haven tool at its place. Gives the project whose order of
    // sessions a client must read again, or nil when the session is at the end.
    mutating func addToolSession(_ session: StoredSession, at place: ToolSessionPlace, ended: [StoredSession] = []) throws -> UUID? {
        var session = session
        session.project = place.project
        session.group = place.group
        session.nextTo = place.nextTo
        addSession(session)

        guard place.nextTo != nil else {
            return nil
        }
        _ = try moveSession(session.id, to: place.project, group: place.group, before: place.before, ended: ended)
        return place.project
    }

    // MARK: - Sessions

    // A new session comes at the end of the order of its project. A session that continues an
    // ended session takes the place of that session.
    mutating func addSession(_ session: StoredSession) {
        sessions.removeAll { $0.id == session.id }
        sessions.append(session)

        guard let index = projects.firstIndex(where: { $0.id == session.project }) else {
            return
        }
        var order = projects[index].sessionOrder ?? []
        if let continued = session.continues, let place = order.firstIndex(of: continued) {
            order[place] = session.id
        } else if !order.contains(session.id) {
            order.append(session.id)
        }
        projects[index].sessionOrder = order
    }

    mutating func changeSession(_ id: SessionID, _ change: (inout StoredSession) -> Void) throws {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else {
            throw StateError.sessionNotFound
        }
        change(&sessions[index])
    }

    // MARK: - Devices

    func device(withKey key: NoisePublicKey) -> StoredDevice? {
        devices.first { $0.publicKey == key }
    }

    // A device that pairs again with the same key replaces its old line.
    @discardableResult
    mutating func addDevice(name: String, kind: DeviceKind, publicKey: NoisePublicKey, at time: Date) -> StoredDevice {
        let device = StoredDevice(
            id: UUID(),
            name: StoredDevice.cleanName(name, kind: kind),
            kind: kind,
            publicKey: publicKey,
            pairedAt: time.toTheSecond
        )
        devices.removeAll { $0.publicKey == publicKey }
        devices.append(device)
        return device
    }

    mutating func removeDevice(_ id: UUID) throws {
        guard devices.contains(where: { $0.id == id }) else {
            throw StateError.deviceNotFound
        }
        devices.removeAll { $0.id == id }
    }

    mutating func deviceWasSeen(_ id: UUID, at time: Date) {
        guard let index = devices.firstIndex(where: { $0.id == id }) else {
            return
        }
        devices[index].lastSeen = time.toTheSecond
    }

    // MARK: - Checks

    private static func checked(_ name: String) throws -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw StateError.emptyName
        }
        return name
    }

    private static func checkedGroupName(_ name: String) throws -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw StateError.emptyGroupName
        }
        return String(name.prefix(ProjectGroup.longestName))
    }

    // One form for each folder, so two ways to write the same folder are equal: no link in the
    // path, no dots and no slash at the end.
    static func clean(_ folder: String) -> String {
        let path = URL(filePath: folder, directoryHint: .isDirectory).resolvingSymlinksInPath().standardizedFileURL.path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    static func isFolder(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    // The names in the state that a crash report must not hold.
    var privateNames: Set<String> {
        var names = Set(projects.flatMap(\.privateNames))
        names.formUnion(sessions.flatMap(\.privateNames))
        names.formUnion(devices.map(\.name))
        names.formUnion(templates.templates.map(\.name))
        names.insert(haven.name)
        return names
    }
}
