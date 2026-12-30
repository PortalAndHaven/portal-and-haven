import Foundation
import HavenCore
import HavenLink
import HavenNoise

enum StateError: Error, Equatable, CustomStringConvertible {
    case emptyName
    case emptyHavenName
    case folderNotFound(String)
    case diskDoesNotAnswer(String)
    case folderNotReadable(String)
    case projectNotFound
    case homeFolderStays
    case sessionNotFound
    case deviceNotFound
    case personNotFound
    case emptyGroupName
    case groupNotFound

    var description: String {
        switch self {
        case .emptyGroupName: "A group needs a name."
        case .groupNotFound: "This group no longer exists."
        case .emptyName: "A project needs a name."
        case .emptyHavenName: "Haven needs a name."
        case .folderNotFound(let folder): "The folder \(folder) doesn't exist."
        case .diskDoesNotAnswer(let folder): "The disk with the folder \(folder) doesn't answer. Try again in a moment."
        case .folderNotReadable(let folder): "Haven doesn't have permission to read the folder \(folder)."
        case .projectNotFound: "This project no longer exists."
        case .homeFolderStays: "The Home folder project can't be removed."
        case .sessionNotFound: "This session no longer exists."
        case .deviceNotFound: "This device is no longer paired with this Haven."
        case .personNotFound: "This person is no longer in Haven's list."
        }
    }

    // The reason why `HavenState.isFolder` is false.
    static func noFolder(at path: String) -> StateError {
        DiskLook.isLate(for: path) ? .diskDoesNotAnswer(path) : .folderNotFound(path)
    }
}

// Everything that the daemon keeps between two starts, except the ended sessions. The order of
// the projects is the order in the list.
struct HavenState: Codable, Equatable {
    // Version 5 has the same fields as version 4. The keys of its devices are in a new item of the
    // keychain, so a Haven of before 0.7.1 must not use this file.
    static let currentVersion = 5
    static let homeFolderName = "Home folder"

    var version = currentVersion
    var haven: HavenInfo
    var settings = HavenSettings()
    var projects: [Project]
    var sessions: [StoredSession] = []
    var devices: [StoredDevice] = []
    // The different people with whom the user shared a session. What they can see now is only in memory:
    // see `ShareDesk`.
    var people: [StoredDevice] = []
    // On: the user removed Portal on the Mac with Haven from the devices.
    var blocksLocalPortal = false
    // The templates that the user made in Portal.
    var templates = TemplateList()
    // The setting "Colors and font" of Portal for this Haven.
    var colorsAndFont = ColorsAndFont.fromHaven

    init(havenName: String, homeFolder: String) {
        haven = HavenInfo(id: UUID(), name: havenName)
        projects = [Project(id: UUID(), name: Self.homeFolderName, folder: Self.clean(homeFolder), isHomeFolder: true, groups: [], sessionOrder: [], listOrder: [])]
    }

    // A file of an older version has no settings, no devices, no templates, no groups and no
    // colors and font. It gets the settings of a new Haven. It accepts Portal on the Mac. A
    // project of such a file gets an empty list of groups, so each client sees that this Haven
    // knows the groups.
    //
    // A project of a file of before the one order gets that order here: its groups and then its
    // sessions, as each list showed them. So each client sees that this Haven keeps the one
    // order, and nothing moves for the user.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decode(Int.self, forKey: .version)
        haven = try values.decode(HavenInfo.self, forKey: .haven)
        settings = try values.decodeIfPresent(HavenSettings.self, forKey: .settings) ?? HavenSettings()
        let stored = try values.decode([StoredSession].self, forKey: .sessions)
        projects = try values.decode([Project].self, forKey: .projects).map { project in
            var project = project
            project.groups = project.groups ?? []
            project.sessionOrder = project.sessionOrder ?? []
            if project.listOrder == nil {
                let order = ProjectOrder(project)
                let own = stored
                    .filter { $0.project == project.id }
                    .sorted { order.place(ofSession: $0.id, startedAt: $0.startedAt) < order.place(ofSession: $1.id, startedAt: $1.startedAt) }
                let known = Set(project.sessionOrder ?? [])
                let sessions = (project.sessionOrder ?? []) + own.map(\.id).filter { !known.contains($0) }
                project.listOrder = (project.groups ?? []).map { .group($0.id) } + sessions.map { .session($0) }
                project.sessionOrder = sessions
            }
            return project
        }
        sessions = stored
        devices = try values.decodeIfPresent([StoredDevice].self, forKey: .devices) ?? []
        people = try values.decodeIfPresent([StoredDevice].self, forKey: .people) ?? []
        blocksLocalPortal = try values.decodeIfPresent(Bool.self, forKey: .blocksLocalPortal) ?? false
        templates = try values.decodeIfPresent(TemplateList.self, forKey: .templates) ?? TemplateList()
        colorsAndFont = try values.decodeIfPresent(ColorsAndFont.self, forKey: .colorsAndFont) ?? .fromHaven
    }

    var homeFolderProject: Project {
        projects.first { $0.isHomeFolder } ?? projects[0]
    }

    // The user can rename the home folder of the Mac after the first start of Haven.
    mutating func followHomeFolder(_ folder: String) {
        guard let index = projects.firstIndex(where: \.isHomeFolder) else {
            return
        }
        projects[index].folder = Self.clean(folder)
    }

    // MARK: - The Haven

    mutating func renameHaven(to name: String) throws {
        let name = PlainText.name(name, longest: HavenInfo.longestName)
        guard !name.isEmpty else {
            throw StateError.emptyHavenName
        }
        haven.name = name
    }

    // MARK: - Projects

    @discardableResult
    mutating func addProject(name: String, folder: String, folderExists: (String) -> Bool = HavenState.isFolder) throws -> Project {
        let name = try Self.checked(name)
        let folder = Self.clean(folder)
        guard folderExists(folder) else {
            throw StateError.noFolder(at: folder)
        }

        let project = Project(id: UUID(), name: name, folder: folder, groups: [], sessionOrder: [], listOrder: [])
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

    // A client can send an order of a moment before. So a project that is not in the list comes
    // after the others, in the order of before, and an id of a removed project does nothing.
    mutating func orderProjects(_ order: [UUID]) {
        projects = projects.inOrder(of: order, by: \.id)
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

    // A new group goes directly after the last group of the order, and first when the project
    // has no group. With `before` it goes before that item of the top level of the project.
    // `ended` are the ended sessions that the lists still show, so they keep their place.
    @discardableResult
    mutating func addGroup(to project: UUID, name: String, before: ProjectItem? = nil, ended: [StoredSession] = []) throws -> ProjectGroup {
        let name = try Self.checkedGroupName(name)
        guard let index = projects.firstIndex(where: { $0.id == project }) else {
            throw StateError.projectNotFound
        }

        let listed = listed(with: ended)
        var sequence = orderedItems(of: project, in: listed)
        let position: Int
        if let before, let place = sequence.firstIndex(of: before), isAtTheTopLevel(before, of: projects[index], in: listed) {
            position = place
        } else if let last = sequence.lastIndex(where: { $0.group != nil }) {
            position = last + 1
        } else {
            position = 0
        }

        let group = ProjectGroup(id: UUID(), name: name)
        projects[index].groups = (projects[index].groups ?? []) + [group]
        sequence.insert(.group(group.id), at: position)
        setOrder(sequence, ofProjectAt: index)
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

    // The sessions of the group stay in its project. They take the place of the group in the
    // order, in their own order. Gives the project and the sessions that left the group. A
    // template with the group starts in the project from now on. `ended` are the ended sessions
    // that the lists still show.
    mutating func removeGroup(_ id: UUID, ended: [StoredSession] = []) throws -> (project: UUID, sessions: [SessionID]) {
        let (projectIndex, groupIndex) = try place(ofGroup: id)
        let project = projects[projectIndex].id
        let listed = listed(with: ended)
        let members = Set(listed.filter { $0.project == project && $0.group == id }.map(\.id))
        let sequence = orderedItems(of: project, in: listed)
        let ofTheGroup = sequence.filter { $0.session.map(members.contains) ?? false }
        var others = sequence.filter { !ofTheGroup.contains($0) }
        let place = others.firstIndex(of: .group(id)) ?? others.count
        others.removeAll { $0 == .group(id) }
        others.insert(contentsOf: ofTheGroup, at: min(place, others.count))

        projects[projectIndex].groups?.remove(at: groupIndex)
        templates.forgetGroup(id)
        setOrder(others, ofProjectAt: projectIndex)

        var left: [SessionID] = []
        for index in sessions.indices where sessions[index].group == id {
            sessions[index].group = nil
            left.append(sessions[index].id)
        }
        return (project, left)
    }

    // Puts a group before an item of the top level of its project, or at the end with no item.
    // The sessions of the group go with it, because a list shows them below their group. A group
    // stays in its project. Gives the project.
    @discardableResult
    mutating func moveGroup(_ id: UUID, before: ProjectItem?, ended: [StoredSession] = []) throws -> UUID {
        let (projectIndex, _) = try place(ofGroup: id)
        let project = projects[projectIndex]
        guard before != .group(id) else {
            return project.id
        }

        let listed = listed(with: ended)
        var sequence = orderedItems(of: project.id, in: listed).filter { $0 != .group(id) }
        let position: Int
        if let before, let place = sequence.firstIndex(of: before), isAtTheTopLevel(before, of: project, in: listed) {
            position = place
        } else {
            position = sequence.count
        }
        sequence.insert(.group(id), at: position)
        setOrder(sequence, ofProjectAt: projectIndex)
        return project.id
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

    // MARK: - The one order of the groups and the sessions

    // Puts a session into a project of this Haven, into a group of that project or directly into
    // it. In a group it goes before the session `before` of that group, or after the last session
    // of the group. Directly in the project it goes before the session `before` or the group
    // `beforeGroup` of the top level, or at the end of the project. `ended` are the ended sessions
    // that the lists still show, so they keep their place. The session can be one of them: the
    // history then needs its new project and group from the caller. Gives the projects whose
    // order changed.
    mutating func moveSession(
        _ id: SessionID,
        to project: UUID,
        group: UUID?,
        before: SessionID?,
        beforeGroup: UUID? = nil,
        ended: [StoredSession] = []
    ) throws -> [UUID] {
        let listed = listed(with: ended)
        guard var moved = listed.first(where: { $0.id == id }) else {
            throw StateError.sessionNotFound
        }
        let targetIndex = try index(ofPlace: project, group: group)

        let source = moved.project
        let others = listed.filter { $0.id != id }

        var sequence = orderedItems(of: project, in: others)
        let target = projects[targetIndex]
        let groupOf = Dictionary(others.filter { $0.project == project }.map { ($0.id, target.group($0.group)?.id) }) { first, _ in first }
        let isInThePlace = { (item: ProjectItem) -> Bool in
            guard let session = item.session, let itsGroup = groupOf[session] else {
                return false
            }
            return itsGroup == group
        }
        let position: Int
        if group == nil, let beforeGroup, let index = sequence.firstIndex(of: .group(beforeGroup)) {
            position = index
        } else if let before, let index = sequence.firstIndex(of: .session(before)), isInThePlace(sequence[index]) {
            position = index
        } else if let group, let last = sequence.lastIndex(where: isInThePlace) ?? sequence.firstIndex(of: .group(group)) {
            position = last + 1
        } else {
            position = sequence.count
        }

        moved.project = project
        moved.group = group
        if let sessionIndex = sessions.firstIndex(where: { $0.id == id }) {
            sessions[sessionIndex] = moved
        }
        sequence.insert(.session(id), at: position)
        setOrder(sequence, ofProjectAt: targetIndex)

        guard source != project, let sourceIndex = projects.firstIndex(where: { $0.id == source }) else {
            return [project]
        }
        setOrder(orderedItems(of: source, in: others), ofProjectAt: sourceIndex)
        return [source, project]
    }

    private func listed(with ended: [StoredSession]) -> [StoredSession] {
        sessions + ended.filter { ended in !sessions.contains { $0.id == ended.id } }
    }

    // True for a group of the project and for a session directly in the project.
    private func isAtTheTopLevel(_ item: ProjectItem, of project: Project, in listed: [StoredSession]) -> Bool {
        switch item {
        case .group(let id):
            project.group(id) != nil
        case .session(let id):
            listed.contains { $0.id == id && $0.project == project.id && project.group($0.group) == nil }
        }
    }

    // `sessionOrder` is the one order without the groups. So a Portal of before the one order
    // shows the sessions in the same order.
    private mutating func setOrder(_ items: [ProjectItem], ofProjectAt index: Int) {
        projects[index].listOrder = items
        projects[index].sessionOrder = items.compactMap(\.session)
    }

    // The groups and the sessions of a project in the one order of the lists.
    func orderedItems(of project: UUID, in listed: [StoredSession]) -> [ProjectItem] {
        let value = projects.first { $0.id == project }
        let order = ProjectOrder(value)
        let groups = (value?.groups ?? []).map { (item: ProjectItem.group($0.id), place: order.place(ofGroup: $0.id)) }
        let sessions = listed
            .filter { $0.project == project }
            .map { (item: ProjectItem.session($0.id), place: order.place(ofSession: $0.id, startedAt: $0.startedAt)) }
        return (groups + sessions).sorted { $0.place < $1.place }.map(\.item)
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
        let sessions = Dictionary(listed.map { ($0.id, $0) }) { first, _ in first }
        return orderedItems(of: project, in: listed).compactMap { $0.session.flatMap { sessions[$0] } }
    }

    // A session that the lists no longer show leaves the order of its project.
    mutating func forgetOrder(of id: SessionID) {
        for index in projects.indices {
            projects[index].sessionOrder?.removeAll { $0 == id }
            projects[index].listOrder?.removeAll { $0 == .session(id) }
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

    // Where a new session from the haven tool goes. `before` applies only with `nextTo`. In a
    // group it is a session of that group. Directly in a project it can also be a group.
    struct ToolSessionPlace: Equatable {
        var project: UUID
        var group: UUID?
        var nextTo: SessionID?
        var before: ProjectItem?
    }

    // With `nextTo` the new session goes next to that session: in its project and its group,
    // directly after it. Sessions that started next to the same session keep the order of their
    // start. So the new one goes after each session that follows that session directly and that
    // started next to it, or next to a session that started next to it. A group that follows
    // ends that row, so the new session goes before that group. `ended` are the ended sessions
    // that the lists still show.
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
        let listed = listed(with: ended)
        let startedNextTo = Dictionary(listed.map { ($0.id, $0.nextTo) }) { first, _ in first }
        let groupOf = Dictionary(listed.map { ($0.id, project.group($0.group)?.id) }) { first, _ in first }
        let afterTheNeighbor = orderedItems(of: project.id, in: listed)
            .filter { item in
                switch item {
                case .group: group == nil
                case .session(let id): groupOf[id] == .some(group)
                }
            }
            .drop { $0 != .session(nextTo) }
            .dropFirst()
        let before = afterTheNeighbor.first { item in
            guard let session = item.session else {
                return true
            }
            return !Self.session(session, belongsTo: nextTo, in: startedNextTo)
        }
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
        _ = try moveSession(
            session.id,
            to: place.project,
            group: place.group,
            before: place.before?.session,
            beforeGroup: place.before?.group,
            ended: ended
        )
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
        let project = projects[index]
        var order = project.listOrder ?? (project.groups ?? []).map { .group($0.id) } + (project.sessionOrder ?? []).map { .session($0) }
        if let continued = session.continues, let place = order.firstIndex(of: .session(continued)) {
            order[place] = .session(session.id)
        } else if !order.contains(.session(session.id)) {
            order.append(.session(session.id))
        }
        setOrder(order, ofProjectAt: index)
    }

    mutating func changeSession(_ id: SessionID, _ change: (inout StoredSession) -> Void) throws {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else {
            throw StateError.sessionNotFound
        }
        change(&sessions[index])
    }

    // MARK: - Devices

    // Only Portal for the iPhone and the iPad reads the notes in iCloud. Without such a device, no name of a
    // session has a reason to go there.
    var sendsNotes: Bool {
        settings.sendsNotifications && devices.contains { $0.kind != .mac }
    }

    func device(withKey key: NoisePublicKey) -> StoredDevice? {
        devices.first { $0.publicKey == key }
    }

    // A device that pairs again with the same key replaces its old line.
    @discardableResult
    mutating func addDevice(name: String, kind: DeviceKind, publicKey: NoisePublicKey, at time: Date) -> StoredDevice {
        let device = newLine(name: name, kind: kind, publicKey: publicKey, at: time)
        devices.append(device)
        return device
    }

    // The same for a different person, who gets only the sessions that the user shares. The user chooses a
    // person by name for the next share, so a second "iPhone" gets the name "iPhone 2".
    @discardableResult
    mutating func addPerson(name: String, kind: DeviceKind, publicKey: NoisePublicKey, at time: Date) -> StoredDevice {
        var person = newLine(name: name, kind: kind, publicKey: publicKey, at: time)
        let first = person.name
        var number = 2
        while people.contains(where: { $0.name == person.name }) {
            person.name = "\(first) \(number)"
            number += 1
        }
        people.append(person)
        return person
    }

    // One key is in one of the two lists, so the last choice of the user counts.
    private mutating func newLine(name: String, kind: DeviceKind, publicKey: NoisePublicKey, at time: Date) -> StoredDevice {
        devices.removeAll { $0.publicKey == publicKey }
        people.removeAll { $0.publicKey == publicKey }
        return StoredDevice(
            id: UUID(),
            name: StoredDevice.cleanName(name, kind: kind),
            kind: kind,
            publicKey: publicKey,
            pairedAt: time.toTheSecond
        )
    }

    mutating func removePerson(_ id: UUID) throws {
        guard people.contains(where: { $0.id == id }) else {
            throw StateError.personNotFound
        }
        people.removeAll { $0.id == id }
    }

    mutating func personWasSeen(_ id: UUID, at time: Date) {
        guard let index = people.firstIndex(where: { $0.id == id }) else {
            return
        }
        people[index].lastSeen = time.toTheSecond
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
        let name = PlainText.name(name, longest: Project.longestName)
        guard !name.isEmpty else {
            throw StateError.emptyName
        }
        return name
    }

    private static func checkedGroupName(_ name: String) throws -> String {
        let name = PlainText.name(name, longest: ProjectGroup.longestName)
        guard !name.isEmpty else {
            throw StateError.emptyGroupName
        }
        return name
    }

    static func clean(_ folder: String) -> String {
        DiskLook.answer(for: folder) { GivenFolder.clean(folder) } ?? GivenFolder.withoutDots(folder)
    }

    // False also for a folder on a disk that does not answer.
    static func isFolder(_ path: String) -> Bool {
        DiskLook.answer(for: path) { GivenFolder.isFolder(path) } ?? false
    }

    // The names in the state that a crash report must not hold.
    var privateNames: Set<String> {
        var names = Set(projects.flatMap(\.privateNames))
        names.formUnion(sessions.flatMap(\.privateNames))
        names.formUnion(devices.map(\.name))
        names.formUnion(people.map(\.name))
        names.formUnion(templates.templates.map(\.name))
        names.insert(haven.name)
        return names
    }
}
