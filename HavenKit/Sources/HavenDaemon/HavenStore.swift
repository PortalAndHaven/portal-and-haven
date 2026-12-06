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
        state = changed
        if savingLater {
            hasUnsavedChanges = true
        } else {
            try save()
        }
        return result
    }

    func saveIfNeeded() throws {
        if hasUnsavedChanges {
            try save()
        }
    }

    // MARK: - Ended sessions

    @discardableResult
    func endSession(_ id: SessionID, at time: Date, exit: ProgramExit?) throws -> StoredSession {
        guard var session = state.sessions.first(where: { $0.id == id }) else {
            throw StateError.sessionNotFound
        }
        session.endedAt = time.toTheSecond
        session.exit = exit

        try append(session)
        try update { $0.sessions.removeAll { $0.id == id } }
        return session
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
        let all = endedSessions()
        let removed = all.filter(isOld)
        guard !removed.isEmpty else {
            return []
        }

        let lines = try all.filter { !isOld($0) }.map { try Self.line(of: $0) }
        try Self.write(Data(lines.joined().utf8), to: endedFile)
        return removed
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
