import Foundation
import HavenCore
import HavenLink
import HavenWire

enum StoreError: Error, Equatable, CustomStringConvertible {
    case newerVersion(Int)

    var description: String {
        switch self {
        case .newerVersion(let version): "The state file has version \(version). This Haven is too old to read it."
        }
    }
}

// Reads and writes the state of the daemon. The daemon works on one thread, so one store owns the
// files and nothing else reads or writes them.
//
// The ended sessions are in a file of their own, with one line for each session. So the state file
// stays small when the history gets long.
final class HavenStore {
    private(set) var state: HavenState

    private let stateFile: URL
    private let endedFile: URL
    private let folder: URL
    private var hasUnsavedChanges = false

    init(folder: URL, havenName: @autoclosure () -> String, homeFolder: String, now: Date = .now) throws {
        self.folder = folder
        stateFile = folder.appending(path: "state.json", directoryHint: .notDirectory)
        endedFile = folder.appending(path: "ended-sessions.jsonl", directoryHint: .notDirectory)

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        if let stored = try Self.read(stateFile, setAsideAt: now) {
            state = stored
            state.version = HavenState.currentVersion
            state.followHomeFolder(homeFolder)
            // The file gets the new version soon after the start, so an older Haven leaves it alone.
            hasUnsavedChanges = state != stored
        } else {
            state = HavenState(havenName: havenName(), homeFolder: homeFolder)
            try save()
        }
    }

    // Each change goes through here, so the file has the state of the daemon.
    //
    // A program can change its title many times in a second. Such a change can wait for
    // `saveIfNeeded`, so the file is not written each time.
    @discardableResult
    func update<Result>(savingLater: Bool = false, _ change: (inout HavenState) throws -> Result) throws -> Result {
        var changed = state
        let result = try change(&changed)

        guard changed != state else {
            return result
        }
        let earlier = state
        state = changed
        guard !savingLater else {
            hasUnsavedChanges = true
            return result
        }
        // A change that the file does not have must not stay in memory. The caller tells the user
        // that the change failed.
        do {
            try save()
        } catch {
            state = earlier
            throw error
        }
        return result
    }

    func saveIfNeeded() throws {
        if hasUnsavedChanges {
            try save()
        }
    }

    // MARK: - Ended sessions

    // A session of an AI tool goes to the history. A search then finds it later. A terminal goes
    // to the history only when it crashed. The sidebar can then show the crash. Each other
    // terminal is gone. Nil means that the session is gone.
    //
    // `toolAtTheEnd` is the tool that left the session because the session ended. The session
    // then counts as a session of that tool.
    @discardableResult
    func endSession(_ id: SessionID, at time: Date, exit: ProgramExit?, toolAtTheEnd: String? = nil) throws -> StoredSession? {
        guard var session = state.sessions.first(where: { $0.id == id }) else {
            throw StateError.sessionNotFound
        }
        session.endedAt = time.toTheSecond
        session.exit = exit
        session.tool = session.tool ?? toolAtTheEnd ?? session.toolOfTheProgram
        let summary = SessionSummary(session, live: nil)
        let staysInTheHistory = summary.isOfAnAITool || summary.needsClose

        if staysInTheHistory {
            try append(session)
        }
        // A session that waits for "Close" keeps its place in the lists.
        try update { state in
            state.sessions.removeAll { $0.id == id }
            if !summary.needsClose {
                state.forgetOrder(of: id)
            }
        }
        return staysInTheHistory ? session : nil
    }

    // The user closed a session that crashed or that Haven lost. A terminal leaves the history. A
    // session of an AI tool stays. A search then finds it later. Nil means that the session is gone.
    @discardableResult
    func closeEndedSession(_ id: SessionID, at time: Date) throws -> StoredSession? {
        guard var session = endedSessions().first(where: { $0.id == id }) else {
            throw StateError.sessionNotFound
        }
        try update { $0.forgetOrder(of: id) }
        guard SessionSummary(session, live: nil).isOfAnAITool else {
            try rewriteHistory { $0.id == id ? .remove : .keep }
            return nil
        }

        session.closedAt = time.toTheSecond
        try rewriteHistory { $0.id == id ? .replace(session) : .keep }
        return session
    }

    // An ended session gets a new project and group in the history. The state has its place in
    // the order of the project, when the lists still show the session.
    @discardableResult
    func moveEndedSession(_ id: SessionID, to project: UUID, group: UUID?) throws -> StoredSession {
        guard var session = endedSessions().first(where: { $0.id == id }) else {
            throw StateError.sessionNotFound
        }
        session.project = project
        session.group = group
        try rewriteHistory { $0.id == id ? .replace(session) : .keep }
        return session
    }

    // The names that a crash report must not hold: those of the state and of the history.
    var privateNames: Set<String> {
        state.privateNames.union(endedSessions().flatMap(\.privateNames))
    }

    func endedSessions() -> [StoredSession] {
        guard let text = try? String(contentsOf: endedFile, encoding: .utf8) else {
            return []
        }
        return text.split(separator: "\n").compactMap { line in
            try? Self.decoder.decode(StoredSession.self, from: Data(line.utf8))
        }
    }

    @discardableResult
    func removeEndedSessions(where isOld: (StoredSession) -> Bool) throws -> [StoredSession] {
        let removed = endedSessions().filter(isOld)
        guard !removed.isEmpty else {
            return []
        }

        try rewriteHistory { isOld($0) ? .remove : .keep }
        try update { state in
            for session in removed {
                state.forgetOrder(of: session.id)
            }
        }
        return removed
    }

    private enum HistoryChange {
        case keep
        case remove
        case replace(StoredSession)
    }

    // Writes the history again with one change for each session. A line that this version cannot
    // read, for example a line of a newer Haven, stays as it is.
    private func rewriteHistory(_ change: (StoredSession) -> HistoryChange) throws {
        guard let text = try? String(contentsOf: endedFile, encoding: .utf8) else {
            return
        }

        var lines: [String] = []
        for line in text.split(separator: "\n") {
            guard let session = try? Self.decoder.decode(StoredSession.self, from: Data(line.utf8)) else {
                lines.append(line + "\n")
                continue
            }
            switch change(session) {
            case .keep:
                lines.append(line + "\n")
            case .remove:
                break
            case .replace(let changed):
                lines.append(try Self.line(of: changed))
            }
        }
        try Self.write(Data(lines.joined().utf8), to: endedFile)
    }

    private func append(_ session: StoredSession) throws {
        let line = Data(try Self.line(of: session).utf8)
        guard FileManager.default.fileExists(atPath: endedFile.path(percentEncoded: false)) else {
            try Self.write(line, to: endedFile)
            return
        }

        let handle = try FileHandle(forWritingTo: endedFile)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: line)
    }

    // MARK: - Files

    private func save() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try Self.write(try encoder.encode(state), to: stateFile)
        hasUnsavedChanges = false
    }

    // A file that cannot be read stays under a different name. So a person can look at it later,
    // and the daemon can start with an empty state.
    private static func read(_ file: URL, setAsideAt now: Date) throws -> HavenState? {
        guard let data = try? Data(contentsOf: file) else {
            return nil
        }

        if let version = try? decoder.decode(VersionOnly.self, from: data).version, version > HavenState.currentVersion {
            throw StoreError.newerVersion(version)
        }
        if let state = try? decoder.decode(HavenState.self, from: data) {
            return state
        }

        let stamp = Int(now.timeIntervalSince1970)
        let aside = file.deletingLastPathComponent().appending(path: "state.unreadable-\(stamp).json", directoryHint: .notDirectory)
        try FileManager.default.moveItem(at: file, to: aside)
        return nil
    }

    // The new content goes to a new file first and then replaces the old file. So a crash cannot
    // leave half a file. Only the user may read these files.
    private static func write(_ data: Data, to file: URL) throws {
        try data.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path(percentEncoded: false))
    }

    private static func line(of session: StoredSession) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return String(decoding: try encoder.encode(session), as: UTF8.self) + "\n"
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    private struct VersionOnly: Decodable {
        let version: Int
    }
}
