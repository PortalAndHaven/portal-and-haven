import Darwin
import Foundation
import HavenCore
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

// The files that Portal on a different device sends for a session of this Haven. Haven writes each
// one to a folder that only the user can open. The program in the session gets the path, and
// nothing here can know when it is done with the file. So a file stays for 24 hours.
//
// The log gets no name, no path and no byte of a file.
final class ReceivedFiles {
    // For one connection. Portal sends one file at a time for each terminal.
    static let mostAtTheSameTime = 4
    static let lifetime: TimeInterval = 24 * 60 * 60
    private static let nameTries = 5

    private struct ID: Hashable {
        let client: ObjectIdentifier
        let file: UUID
    }

    // A file that did not get its last piece yet.
    private struct Part {
        let descriptor: Int32
        let fileName: String
        let name: ReceivedFileName
        var byteCount = 0
    }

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
    // error, nothing of the file is left.
    func take(_ piece: StoreFile, from client: ObjectIdentifier, now: Date = .now) throws -> String? {
        let id = ID(client: client, file: piece.file)
        guard piece.isStopped != true else {
            drop(id)
            return nil
        }
        do {
            if parts[id] == nil {
                try start(id, name: piece.name, now: now)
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

    // For the start of Haven. No client sends a file at that moment. So each part in the folder is
    // of a Haven that stopped in the middle of a file.
    func cleanUpAtTheStart(now: Date = .now) {
        removeFiles(now: now) { ReceivedFileName.isOfAPart($0) }
    }

    // MARK: - One file

    private func start(_ id: ID, name: String, now: Date) throws {
        removeFiles(now: now)
        guard parts.keys.count(where: { $0.client == id.client }) < Self.mostAtTheSameTime else {
            throw ReceivedFileError.tooManyAtTheSameTime
        }
        try prepareTheFolder()

        let fileName = ReceivedFileName.ofAPart()
        let descriptor = open(path(of: fileName), O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else {
            throw SystemError("open")
        }
        parts[id] = Part(descriptor: descriptor, fileName: fileName, name: ReceivedFileName(name))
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
            let final = path(of: part.name.withRandomCharacters())
            guard renamex_np(path(of: part.fileName), final, UInt32(RENAME_EXCL)) != 0 else {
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
        unlink(path(of: part.fileName))
    }

    // MARK: - The folder

    // macOS can remove a folder in the temporary folder of the user. So each new file makes sure
    // that it is there.
    private func prepareTheFolder() throws {
        let path = folder.path(percentEncoded: false)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch CocoaError.fileWriteOutOfSpace {
            throw SystemError("mkdir", code: ENOSPC)
        } catch {
            // The text of this error has the path of the folder.
            throw SystemError("mkdir", code: EIO)
        }
        guard chmod(path, 0o700) == 0 else {
            throw SystemError("chmod")
        }
    }

    private func removeFiles(now: Date, or isDead: (String) -> Bool = { _ in false }) {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []
        for file in files {
            guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true else {
                continue
            }
            let isOld = values.contentModificationDate.map { now.timeIntervalSince($0) > Self.lifetime } ?? false
            if isOld || isDead(file.lastPathComponent) {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    private func path(of fileName: String) -> String {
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
