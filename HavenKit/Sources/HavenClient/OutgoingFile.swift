import Darwin
import Foundation
import HavenWire
import UniformTypeIdentifiers

// Why Portal cannot send a file to the Mac with Haven. The user reads these texts.
public enum FileSendError: Error, Equatable, LocalizedError {
    // The Haven is older than the message for a file.
    case havenTakesNoFiles
    case tooLarge
    case folder
    case notReadable

    public var errorDescription: String? {
        switch self {
        case .havenTakesNoFiles: "This Haven can't take images or files yet. Update Haven on the Mac where this session runs."
        case .tooLarge: "This file is too large to send. The limit is 50 MB."
        case .folder: "A folder can't be sent. You can send the files inside it."
        case .notReadable: "This file can't be opened, so it wasn't sent."
        }
    }
}

// A file that the user adds to a session of a Haven on a different device: by a paste, by a drop or
// with the button "Add image" of the iPhone.
public struct OutgoingFile: Sendable {
    enum Content: Sendable {
        case memory(@Sendable () async -> Data?)
        case disk(URL)
    }

    // Haven makes the name of its file from this.
    public let name: String
    public let isImage: Bool
    let content: Content

    // An image of the clipboard or of the photo library, which has no file. The bytes can need time,
    // for a new format or for a photo that is still in iCloud. So `bytes` runs when the file goes,
    // and not on the thread of the caller.
    public init(name: String, isImage: Bool, bytes: @escaping @Sendable () async -> Data?) {
        self.name = name
        self.isImage = isImage
        content = .memory(bytes)
    }

    // A file on this device. It can be a folder: `check` tells that.
    public init(at url: URL) {
        name = url.lastPathComponent
        isImage = UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
        content = .disk(url)
    }

    // Finds a problem before Haven gets something of the file.
    func check() throws {
        guard case .disk(let url) = content else {
            return
        }
        var info = stat()
        guard stat(url.path(percentEncoded: false), &info) == 0 else {
            throw FileSendError.notReadable
        }
        switch info.st_mode & S_IFMT {
        case S_IFREG:
            break
        case S_IFDIR:
            throw FileSendError.folder
        default:
            // An open of a pipe waits until a program writes to it.
            throw FileSendError.notReadable
        }
        guard info.st_size <= StoreFile.largestFile else {
            throw FileSendError.tooLarge
        }
    }

    // What Portal shows while the files go.
    public static func progressText(for files: [OutgoingFile]) -> String {
        let areImages = files.allSatisfy(\.isImage)
        guard files.count != 1 else {
            return areImages ? "Sending image…" : "Sending file…"
        }
        return areImages ? "Sending \(files.count) images…" : "Sending \(files.count) files…"
    }
}

// The bytes of a file in the pieces of the message `store file`. A file on disk is never in
// memory as a whole, except a photo with the place where it was made: see `PhotoLocation`.
struct FilePieces {
    private enum Source {
        case memory(Data)
        case disk(FileHandle)
    }

    private var source: Source
    // One piece ahead, because the last piece must say that it is the last.
    private var upcoming = Data()

    init(_ file: OutgoingFile) async throws {
        switch file.content {
        case .memory(let bytes):
            guard let data = await bytes() else {
                throw FileSendError.notReadable
            }
            source = .memory(try Self.checked(file.isImage ? PhotoLocation.removed(from: data) : data))
        case .disk(let url):
            if file.isImage, let photo = try? Data(contentsOf: url, options: .alwaysMapped), PhotoLocation.isIn(photo) {
                source = .memory(try Self.checked(PhotoLocation.removed(from: photo)))
                break
            }
            guard let handle = try? FileHandle(forReadingFrom: url) else {
                throw FileSendError.notReadable
            }
            source = .disk(handle)
        }
        upcoming = try read()
    }

    // Nil for a photo that keeps its place. It must not go then.
    private static func checked(_ data: Data?) throws -> Data {
        guard let data else {
            throw FileSendError.notReadable
        }
        guard data.count <= StoreFile.largestFile else {
            throw FileSendError.tooLarge
        }
        return data
    }

    // An empty file has one empty piece.
    mutating func next() throws -> (bytes: Data, isLast: Bool) {
        let bytes = upcoming
        upcoming = try read()
        return (bytes, upcoming.isEmpty)
    }

    private mutating func read() throws -> Data {
        switch source {
        case .memory(let rest):
            source = .memory(rest.dropFirst(StoreFile.largestPiece))
            return rest.prefix(StoreFile.largestPiece)
        case .disk(let handle):
            do {
                return try handle.read(upToCount: StoreFile.largestPiece) ?? Data()
            } catch {
                throw FileSendError.notReadable
            }
        }
    }
}
