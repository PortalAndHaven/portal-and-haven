#if os(macOS)
import CoreServices
#endif
import Foundation
import HavenCore
import HavenWire

// Why Portal cannot open a file of the Mac with Haven, for the reasons that this device finds. The
// user reads these texts. Haven gives the text of each other reason.
public enum FileOpenError: Error, Equatable, LocalizedError {
    // The Haven is older than the message for this.
    case havenGivesNoFiles
    // For a session on the same Mac.
    case notFound
    case noSpace
    case notStored

    public var errorDescription: String? {
        switch self {
        case .havenGivesNoFiles: "This Haven can't open files yet. Update Haven on the Mac where this session runs."
        case .notFound: "This file can't be found. It may have been moved or deleted."
        case .noSpace: "There isn't enough free space on this device to open this file."
        case .notStored: "Something went wrong while opening this file. Try again."
        }
    }
}

// A copy of a file of the Mac with Haven, on this device.
public struct OpenedFile: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let url: URL
    // The number of bytes.
    public let size: Int
    // The complete path on the Mac with Haven. Nil from a Haven that does not give it.
    public let path: String?

    public var name: String { url.lastPathComponent }

    init(id: UUID, url: URL, size: Int, path: String? = nil) {
        self.id = id
        self.url = url
        self.size = size
        self.path = path
    }

    #if DEBUG
    // For the launch argument that shows a file with no session.
    public init(copyOf file: URL) throws {
        let id = UUID()
        let folder = FileManager.default.temporaryDirectory.appending(path: id.uuidString, directoryHint: .isDirectory)
        let url = folder.appending(path: file.lastPathComponent, directoryHint: .notDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: file, to: url)
        self.init(id: id, url: url, size: try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0, path: file.path(percentEncoded: false))
    }
    #endif

    // For the app that opens a copy on a Mac. A change in the copy would be lost.
    public func makeReadOnly() {
        try? FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path(percentEncoded: false))
    }

    // The file has a folder of its own, so it keeps its name.
    public func remove() {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
}

// How much of a file arrived. Haven refuses a piece of a different version. These checks are for an
// answer that does not follow the rules: it could otherwise fill the disk or ask for pieces without an
// end.
struct ArrivedPieces {
    private(set) var byteCount = 0
    private(set) var version: String?
    private var size: Int?

    mutating func add(_ piece: LinkFilePiece) throws {
        let count = byteCount + piece.bytes.count
        guard
            piece.version == version ?? piece.version,
            piece.size == size ?? piece.size,
            piece.size <= ReadFile.largestFile,
            piece.isLast ? count == piece.size : count < piece.size && !piece.bytes.isEmpty
        else {
            throw HavenRequestError.failed("Haven gave an unexpected answer.")
        }
        (byteCount, version, size) = (count, piece.version, piece.size)
    }
}

// The folder of the files that Portal shows now. A viewer removes its file when it closes. Portal
// can stop before that, so it removes each older file at its start. On a Mac a different app shows the
// file, and Portal cannot know when that app is done. So a file stays there for 24 hours.
public struct OpenedFiles: Sendable {
    static let lifetime: TimeInterval = 24 * 60 * 60

    private let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    // On a Mac, all apps of the user share the temporary folder. So `app` keeps the files of two
    // apps apart.
    public init(app: String) {
        self.init(folder: FileManager.default.temporaryDirectory.appending(path: "\(app).opened-files", directoryHint: .isDirectory))
    }

    public func removeAll() {
        try? FileManager.default.removeItem(at: folder)
    }

    public func removeOld(now: Date = .now) {
        let folders = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for folder in folders {
            let date = try? folder.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            if let date, now.timeIntervalSince(date) > Self.lifetime {
                try? FileManager.default.removeItem(at: folder)
            }
        }
    }

    func start(_ piece: LinkFilePiece) throws -> Part {
        let id = UUID()
        let folder = folder.appending(path: id.uuidString, directoryHint: .isDirectory)
        let url = folder.appending(path: Self.safeName(piece.name), directoryHint: .notDirectory)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try Data().write(to: url, options: .withoutOverwriting)
            #if os(macOS)
            try Self.markAsDownloaded(url)
            #endif
            return Part(file: OpenedFile(id: id, url: url, size: piece.size, path: piece.path), handle: try FileHandle(forWritingTo: url))
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw Self.problem(error)
        }
    }

    #if os(macOS)
    // The mark that a browser gives to a download. macOS then checks a program in the file before it
    // starts, and asks the user. Portal has no sandbox, so macOS does not give the mark by itself.
    private static func markAsDownloaded(_ file: URL) throws {
        var file = file
        var values = URLResourceValues()
        values.quarantineProperties = [kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload as String]
        try file.setResourceValues(values)
    }
    #endif

    // The name comes from a different device. It must stay inside the folder of the file. A character
    // that changes the direction of the text can hide the real ending of the name in Finder.
    static func safeName(_ given: String) -> String {
        let scalars = given.unicodeScalars.filter { $0 != "/" && $0.properties.generalCategory != .control && !PlainText.changesTheDirection($0) }
        let name = String(String.UnicodeScalarView(scalars))
        return ["", ".", ".."].contains(name) ? "file" : name
    }

    private static func problem(_ error: any Error) -> FileOpenError {
        (error as? CocoaError)?.code == .fileWriteOutOfSpace ? .noSpace : .notStored
    }

    // A file that did not get its last piece yet. A large file is never in memory as a whole.
    struct Part {
        private let file: OpenedFile
        private let handle: FileHandle

        fileprivate init(file: OpenedFile, handle: FileHandle) {
            self.file = file
            self.handle = handle
        }

        func add(_ piece: LinkFilePiece) throws {
            do {
                try handle.write(contentsOf: piece.bytes)
            } catch {
                throw OpenedFiles.problem(error)
            }
        }

        func finish() throws -> OpenedFile {
            do {
                try handle.close()
            } catch {
                throw OpenedFiles.problem(error)
            }
            return file
        }

        func remove() {
            try? handle.close()
            file.remove()
        }
    }
}
