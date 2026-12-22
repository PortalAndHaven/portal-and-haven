import Darwin
import Foundation
import Testing
@testable import HavenClient
@testable import HavenWire

struct OutgoingFileTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "outgoing-\(UUID().uuidString)", directoryHint: .isDirectory)

    private func file(_ name: String, _ bytes: Data = Data("text".utf8)) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name, directoryHint: .notDirectory)
        try bytes.write(to: url)
        return url
    }

    private func cleanUp() {
        try? FileManager.default.removeItem(at: folder)
    }

    private func pieces(of file: OutgoingFile) async throws -> [(bytes: Data, isLast: Bool)] {
        var reader = try await FilePieces(file)
        var pieces: [(bytes: Data, isLast: Bool)] = []
        repeat {
            pieces.append(try reader.next())
        } while pieces.last?.isLast == false
        return pieces
    }

    private func bytes(_ count: Int) -> Data {
        Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 7) })
    }

    // The text for one image, for more images, for one file and for a mix.
    @Test func theTextNamesImagesOnlyWhenEachFileIsAnImage() {
        let image = OutgoingFile(at: URL(filePath: "/tmp/photo.JPG"))
        let copied = OutgoingFile(name: "image.png", isImage: true) { nil }
        let text = OutgoingFile(at: URL(filePath: "/tmp/notes.txt"))

        #expect(OutgoingFile.progressText(for: [image]) == "Sending image…")
        #expect(OutgoingFile.progressText(for: [image, copied, image]) == "Sending 3 images…")
        #expect(OutgoingFile.progressText(for: [text]) == "Sending file…")
        #expect(OutgoingFile.progressText(for: [image, text]) == "Sending 2 files…")
    }

    @Test func aFolderAndALinkToAFolderCannotGo() throws {
        defer { cleanUp() }
        _ = try file("notes.txt")
        let link = folder.appending(path: "link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: FileManager.default.temporaryDirectory)

        #expect(throws: FileSendError.folder) { try OutgoingFile(at: folder).check() }
        #expect(throws: FileSendError.folder) { try OutgoingFile(at: link).check() }
    }

    @Test func aFileThatIsGoneAndAPipeCannotGo() throws {
        defer { cleanUp() }
        let gone = try file("gone.txt").deletingLastPathComponent().appending(path: "other.txt")
        let pipe = folder.appending(path: "pipe")
        mkfifo(pipe.path(percentEncoded: false), 0o600)

        #expect(throws: FileSendError.notReadable) { try OutgoingFile(at: gone).check() }
        #expect(throws: FileSendError.notReadable) { try OutgoingFile(at: pipe).check() }
    }

    @Test func theLimitIsFiftyMegabytes() async throws {
        defer { cleanUp() }
        let url = try file("large.bin", Data())
        #expect(truncate(url.path(percentEncoded: false), 50_000_000) == 0)
        try OutgoingFile(at: url).check()

        #expect(truncate(url.path(percentEncoded: false), 50_000_001) == 0)

        #expect(throws: FileSendError.tooLarge) { try OutgoingFile(at: url).check() }
        await #expect(throws: FileSendError.tooLarge) {
            try await FilePieces(OutgoingFile(name: "large.bin", isImage: false) { Data(count: 50_000_001) })
        }
    }

    @Test(arguments: [0, 1, StoreFile.largestPiece, StoreFile.largestPiece + 1, 3 * StoreFile.largestPiece])
    func thePiecesOfAFileAreItsBytesAndOnlyTheLastOneSaysThatItIsTheLast(count: Int) async throws {
        defer { cleanUp() }
        let bytes = bytes(count)
        let url = try file("data.bin", bytes)

        for file in [OutgoingFile(at: url), OutgoingFile(name: "data.bin", isImage: false) { bytes }] {
            let pieces = try await pieces(of: file)

            #expect(pieces.reduce(Data()) { $0 + $1.bytes } == bytes)
            #expect(pieces.count == max(1, (count + StoreFile.largestPiece - 1) / StoreFile.largestPiece))
            #expect(pieces.allSatisfy { $0.bytes.count <= StoreFile.largestPiece })
            #expect(pieces.dropLast().allSatisfy { !$0.isLast })
        }
    }

    @Test func anImageThatGivesNoBytesCannotGo() async {
        await #expect(throws: FileSendError.notReadable) {
            try await FilePieces(OutgoingFile(name: "image.png", isImage: true) { nil })
        }
    }

    @Test func theTextsOfTheProblems() {
        #expect(FileSendError.havenTakesNoFiles.localizedDescription == "This Haven can't take images or files yet. Update Haven on the Mac where this session runs.")
        #expect(FileSendError.tooLarge.localizedDescription == "This file is too large to send. The limit is 50 MB.")
        #expect(FileSendError.folder.localizedDescription == "A folder can't be sent. You can send the files inside it.")
    }
}
