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

    var description: String {
        switch self {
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

    init(havenName: String, homeFolder: String) {
        haven = HavenInfo(id: UUID(), name: havenName)
        projects = [Project(id: UUID(), name: Self.homeFolderName, folder: Self.clean(homeFolder), isHomeFolder: true)]
    }

    // A file of an older version has no settings, no devices and no templates. It gets the
    // settings of a new Haven. It accepts Portal on the Mac.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decode(Int.self, forKey: .version)
        haven = try values.decode(HavenInfo.self, forKey: .haven)
        settings = try values.decodeIfPresent(HavenSettings.self, forKey: .settings) ?? HavenSettings()
        projects = try values.decode([Project].self, forKey: .projects)
        sessions = try values.decode([StoredSession].self, forKey: .sessions)
        devices = try values.decodeIfPresent([StoredDevice].self, forKey: .devices) ?? []
        blocksLocalPortal = try values.decodeIfPresent(Bool.self, forKey: .blocksLocalPortal) ?? false
        templates = try values.decodeIfPresent(TemplateList.self, forKey: .templates) ?? TemplateList()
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

        let project = Project(id: UUID(), name: name, folder: folder)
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

    // MARK: - Templates

    // A template can name a project that a different device removed a moment before. Such a
    // template asks for the project at the start.
    mutating func saveTemplate(_ template: Template) throws {
        var template = template
        if let project = template.project, !projects.contains(where: { $0.id == project }) {
            template.project = nil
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

    // MARK: - Sessions

    mutating func addSession(_ session: StoredSession) {
        sessions.removeAll { $0.id == session.id }
        sessions.append(session)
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
}
