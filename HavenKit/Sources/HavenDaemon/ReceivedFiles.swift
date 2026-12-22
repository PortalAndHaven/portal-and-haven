import Darwin
import Foundation
import HavenCore
import HavenLink
import HavenWire

// The texts go to the user of Portal. They name no file and no path.
enum ReceivedFileError: Error, Equatable, CustomStringConvertible {
    case tooLarge
    case tooManyAtTheSameTime
    case noSpace
    case notStored

    var description: String {
        switch self {
        case .tooLarge: "This file is too large to send. The limit is 50 MB."
        case .tooManyAtTheSameTime: "Other files are still on their way to this Haven. You can try again in a moment."
        case .noSpace: "There isn't enough free space on the Mac with this Haven."
        case .notStored: "Something went wrong while sending. Try again."
        }
    }
}

// The files that Portal sends for the sessions of this Haven. Each session has a folder of its
// own that only the user can open. The program in the session gets the path of a file, and
// nothing here can know when it is done with the file. So a file stays while its session runs.
// After the end of the session it stays for the time of the setting "Remove files".
//
// Haven forgets most sessions at their end. So the folder itself keeps the time of the end: it
// is the date of a hidden file in the folder.
//
// The log gets no name, no path and no byte of a file.
final class ReceivedFiles {
    // For one connection. Portal sends one file at a time for each terminal.
    static let mostAtTheSameTime = 4
    // Portal 0.0.9 and older do not tell the session of a file. Nothing here can know when that
    // session ends. So the time of the setting counts from the arrival of such a file, and the
    // file stays for a day or longer.
    static let shortestTimeWithoutASession: TimeInterval = 24 * 60 * 60
    // No session has this id: an id has 8 characters.
    static let folderWithoutASession = "other"
    static let markOfTheEnd = ".ended"
    private static let nameTries = 5

    private struct ID: Hashable {
        let client: ObjectIdentifier
        let file: UUID
    }

    // A file that did not get its last piece yet.
    private struct Part {
        let descriptor: Int32
        let folder: URL
        let fileName: String
        let name: ReceivedFileName
        var byteCount = 0
    }

    // The folder with the folders of the sessions.
    private let folder: URL
    private let log: (String) -> Void
    private var parts: [ID: Part] = [:]

    init(folder: URL, log: @escaping (String) -> Void = { _ in }) {
        self.folder = folder
        self.log = log
    }

    deinit {
        dropEachPart()
    }

    // Takes the next piece of a file. It gives the path of the file after the last piece. After an
    // error, nothing of the file is left. Only the first piece needs the session.
    func take(_ piece: StoreFile, for session: @autoclosure () throws -> SessionID?, from client: ObjectIdentifier) throws -> String? {
        let id = ID(client: client, file: piece.file)
        guard piece.isStopped != true else {
            drop(id)
            return nil
        }
        do {
            if parts[id] == nil {
                try start(id, name: piece.name, in: folder(of: try session()))
            }
            try write(piece.bytes, to: id)
            return piece.isLast ? try finish(id) : nil
        } catch {
            drop(id)
            guard let error = error as? SystemError else {
                throw error
            }
            log("A file of a client was not stored. \(error)")
            throw error.code == ENOSPC || error.code == EDQUOT ? ReceivedFileError.noSpace : .notStored
        }
    }

    // The connection of the client closed. The rest of its files cannot come anymore.
    func forget(_ client: ObjectIdentifier) {
        for id in parts.keys where id.client == client {
            drop(id)
        }
    }

    func dropEachPart() {
        for id in parts.keys {
            drop(id)
        }
    }

    // MARK: - One file

    private func start(_ id: ID, name: String, in folder: URL) throws {
        guard parts.keys.count(where: { $0.client == id.client }) < Self.mostAtTheSameTime else {
            throw ReceivedFileError.tooManyAtTheSameTime
        }
        try prepare(self.folder)
        try prepare(folder)

        let fileName = ReceivedFileName.ofAPart()
        let descriptor = open(Self.path(of: fileName, in: folder), O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else {
            throw SystemError("open")
        }
        parts[id] = Part(descriptor: descriptor, folder: folder, fileName: fileName, name: ReceivedFileName(name))
    }

    private func write(_ bytes: Data, to id: ID) throws {
        guard let part = parts[id], bytes.count <= StoreFile.largestPiece else {
            throw ReceivedFileError.notStored
        }
        guard part.byteCount + bytes.count <= StoreFile.largestFile else {
            throw ReceivedFileError.tooLarge
        }
        try Descriptor.writeAll(part.descriptor, Array(bytes))
        parts[id]?.byteCount += bytes.count
    }

    // The file gets its real name when it is complete. So nobody can open a half file by that name.
    private func finish(_ id: ID) throws -> String {
        guard let part = parts[id] else {
            throw ReceivedFileError.notStored
        }
        for _ in 0..<Self.nameTries {
            let final = Self.path(of: part.name.withRandomCharacters(), in: part.folder)
            guard renamex_np(Self.path(of: part.fileName, in: part.folder), final, UInt32(RENAME_EXCL)) != 0 else {
                Descriptor.close(part.descriptor)
                parts[id] = nil
                return final
            }
            guard errno == EEXIST else {
                throw SystemError("rename")
            }
        }
        throw ReceivedFileError.notStored
    }

    private func drop(_ id: ID) {
        guard let part = parts.removeValue(forKey: id) else {
            return
        }
        Descriptor.close(part.descriptor)
        unlink(Self.path(of: part.fileName, in: part.folder))
        Self.removeIfEmpty(part.folder)
    }

    // MARK: - The folders

    // The path of the folder of a session. Nil when no file is in it. A hidden file does not
    // count, such as a file on its way or a file that Finder makes.
    func folderWithFiles(of session: SessionID) -> String? {
        let path = Self.path(of: session.rawValue, in: folder)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
        return names.contains { !$0.hasPrefix(".") } ? path : nil
    }

    // For the start of Haven. No client sends a file at that moment. So each part in a folder is
    // of a Haven that stopped in the middle of a file.
    func removePartsOfTheRunBefore() {
        for folder in folders() {
            for file in Self.files(in: folder) where ReceivedFileName.isOfAPart(file.lastPathComponent) {
                try? FileManager.default.removeItem(at: file)
            }
            Self.removeIfEmpty(folder)
        }
    }

    // Removes the folder of each session that ended long enough ago, and gives those sessions.
    // `running` has the sessions whose folder is in use. The daemon calls this each few seconds.
    //
    // The first call after the end of a session only writes the time of the end. A next call
    // removes the folder. So a session that Haven loses for a moment keeps its files.
    func removeOld(after removal: FileRemoval, running: Set<SessionID>, now: Date = .now) -> Set<SessionID> {
        var removed: Set<SessionID> = []
        for folder in folders() {
            guard let session = SessionID(folder.lastPathComponent) else {
                removeOldFilesWithoutASession(in: folder, after: removal, now: now)
                continue
            }
            let mark = Self.path(of: Self.markOfTheEnd, in: folder)
            guard !running.contains(session) else {
                unlink(mark)
                continue
            }
            guard let end = Self.date(of: mark) else {
                FileManager.default.createFile(atPath: mark, contents: nil, attributes: [.posixPermissions: 0o600, .modificationDate: now])
                continue
            }
            guard let time = removal.time, now.timeIntervalSince(end) >= time else {
                continue
            }
            if (try? FileManager.default.removeItem(at: folder)) != nil {
                removed.insert(session)
            }
        }
        return removed
    }

    private func removeOldFilesWithoutASession(in folder: URL, after removal: FileRemoval, now: Date) {
        guard let time = removal.time else {
            return
        }
        let longest = max(time, Self.shortestTimeWithoutASession)
        for file in Self.files(in: folder) {
            if let arrival = Self.date(of: file.path(percentEncoded: false)), now.timeIntervalSince(arrival) >= longest {
                try? FileManager.default.removeItem(at: file)
            }
        }
        Self.removeIfEmpty(folder)
    }

    private func folder(of session: SessionID?) -> URL {
        folder.appending(path: session?.rawValue ?? Self.folderWithoutASession, directoryHint: .isDirectory)
    }

    // Only the folders that Haven made. A person can put a different folder or a link next to them.
    private func folders() -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        return items.filter { item in
            let name = item.lastPathComponent
            guard name == Self.folderWithoutASession || SessionID(name) != nil else {
                return false
            }
            return (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        }
    }

    private static func files(in folder: URL) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey])) ?? []
        return items.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }
    }

    // The user can remove a folder at each moment. So each new file makes sure that it is there.
    private func prepare(_ folder: URL) throws {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch CocoaError.fileWriteOutOfSpace {
            throw SystemError("mkdir", code: ENOSPC)
        } catch {
            // The text of this error has the path of the folder.
            throw SystemError("mkdir", code: EIO)
        }
        guard chmod(folder.path(percentEncoded: false), 0o700) == 0 else {
            throw SystemError("chmod")
        }
    }

    // macOS removes a folder this way only when nothing is in it.
    private static func removeIfEmpty(_ folder: URL) {
        rmdir(folder.path(percentEncoded: false))
    }

    private static func date(of path: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }

    private static func path(of fileName: String, in folder: URL) -> String {
        folder.appending(path: fileName, directoryHint: .notDirectory).path(percentEncoded: false)
    }
}

// A safe name for a file on this Mac, from the name that a client gave. The client can give each
// text: a path, a name with "..", a name with control characters or no name at all.
//
// The work is on the scalars of the text and not on its characters. In a text such as "/" with an
// accent after it, the two are one character that is not equal to "/". macOS still sees the "/".
struct ReceivedFileName: Equatable {
    private static let nameWithoutCharacters = "file"
    private static let mostBytes = 100
    private static let mostBytesOfTheExtension = 16
    private static let partExtension = "part"

    let base: String
    // Without the dot. Nil for a name without an extension.
    let fileExtension: String?

    init(_ given: String) {
        let lastPart = given.unicodeScalars.split(separator: "/", omittingEmptySubsequences: false).last ?? []
        var scalars = Array(lastPart.filter(Self.isVisible))
        // A name with a dot at the start is a hidden file.
        scalars = Array(scalars.drop { $0 == "." || $0.properties.isWhitespace })

        var found: String?
        if let dot = scalars.lastIndex(of: "."), let known = Self.fileExtension(scalars[(dot + 1)...]) {
            found = known
            scalars = Array(scalars[..<dot])
        }
        fileExtension = found
        base = Self.shortened(scalars) ?? Self.nameWithoutCharacters
    }

    // Such as "image-1a2b3c4d.png".
    func withRandomCharacters() -> String {
        let name = "\(base)-\(Self.randomCharacters())"
        return fileExtension.map { "\(name).\($0)" } ?? name
    }

    static func ofAPart() -> String {
        ".\(randomCharacters()).\(partExtension)"
    }

    // The name of a complete file never starts with a dot.
    static func isOfAPart(_ fileName: String) -> Bool {
        fileName.hasPrefix(".") && fileName.hasSuffix(".\(partExtension)")
    }

    private static func randomCharacters() -> String {
        UUID().uuidString.prefix(8).lowercased()
    }

    // A control character can change the terminal that shows the path. A format character can
    // change the direction of the text, and the user then reads a different name.
    private static func isVisible(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator: false
        default: true
        }
    }

    // Nil for a text after a dot that is a part of the name, such as in "Notes of 3.12 with Tim".
    private static func fileExtension(_ scalars: ArraySlice<Unicode.Scalar>) -> String? {
        guard !scalars.isEmpty, scalars.count <= mostBytesOfTheExtension else {
            return nil
        }
        guard scalars.allSatisfy({ $0.isASCII && CharacterSet.alphanumerics.contains($0) }) else {
            return nil
        }
        return text(scalars)
    }

    // macOS permits 255 bytes for a name. Nil when no character is left.
    private static func shortened(_ scalars: [Unicode.Scalar]) -> String? {
        var byteCount = 0
        let kept = scalars.prefix { scalar in
            byteCount += UTF8.width(scalar)
            return byteCount <= mostBytes
        }
        let name = text(kept).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    private static func text(_ scalars: some Sequence<Unicode.Scalar>) -> String {
        String(String.UnicodeScalarView(scalars))
    }
}
