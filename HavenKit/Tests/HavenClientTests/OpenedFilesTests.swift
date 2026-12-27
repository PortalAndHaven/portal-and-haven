import Foundation
import HavenWire
import Testing
@testable import HavenClient

struct OpenedFilesTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "opened-files-test-\(UUID().uuidString)", directoryHint: .isDirectory)

    private func piece(_ text: String, size: Int, isLast: Bool, name: String = "User.php", version: String = "1") -> LinkFilePiece {
        LinkFilePiece(request: 1, name: name, size: size, version: version, bytes: Data(text.utf8), isLast: isLast)
    }

    @Test func aFileOfTwoPiecesIsCompleteAndGoesAwayWithItsFolder() throws {
        let files = OpenedFiles(folder: folder)

        var part = try files.start(piece("one ", size: 7, isLast: false))
        try part.add(piece("one ", size: 7, isLast: false))
        try part.add(piece("two", size: 7, isLast: true))
        let file = try part.finish()
        let text = try String(contentsOf: file.url, encoding: .utf8)
        file.remove()

        #expect(text == "one two")
        #expect(file.name == "User.php")
        #expect(file.size == 7)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)) == [])
        files.removeAll()
        #expect(!FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)))
    }

    #if os(macOS)
    @Test func aCopyHasTheMarkOfADownload() throws {
        let files = OpenedFiles(folder: folder)
        defer { files.removeAll() }

        var part = try files.start(piece("one", size: 3, isLast: true))
        try part.add(piece("one", size: 3, isLast: true))
        let file = try part.finish()
        file.makeReadOnly()

        #expect(try file.url.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties?.isEmpty == false)
        #expect(try String(contentsOf: file.url, encoding: .utf8) == "one")
    }
    #endif

    @Test func twoFilesWithTheSameNameStayApart() throws {
        let files = OpenedFiles(folder: folder)
        defer { files.removeAll() }

        let opened = try ["one", "two"].map { text in
            var part = try files.start(piece(text, size: 3, isLast: true))
            try part.add(piece(text, size: 3, isLast: true))
            return try part.finish()
        }

        #expect(try opened.map { try String(contentsOf: $0.url, encoding: .utf8) } == ["one", "two"])
    }

    @Test func aFileGoesAwayAfter24Hours() throws {
        let files = OpenedFiles(folder: folder)
        defer { files.removeAll() }
        var part = try files.start(piece("one", size: 3, isLast: true))
        try part.add(piece("one", size: 3, isLast: true))
        let file = try part.finish()
        file.makeReadOnly()
        let isThere = { FileManager.default.fileExists(atPath: file.url.path(percentEncoded: false)) }

        #expect(try FileManager.default.attributesOfItem(atPath: file.url.path(percentEncoded: false))[.posixPermissions] as? Int == 0o444)
        files.removeOld(now: .now + OpenedFiles.lifetime - 60)
        #expect(isThere())
        files.removeOld(now: .now + OpenedFiles.lifetime + 60)
        #expect(!isThere())
    }

    @Test func aPieceThatDoesNotFitIsRefused() throws {
        let files = OpenedFiles(folder: folder)
        defer { files.removeAll() }
        var part = try files.start(piece("one ", size: 7, isLast: false))
        try part.add(piece("one ", size: 7, isLast: false))

        for wrong in [
            piece("two", size: 7, isLast: true, version: "2"),
            piece("two", size: 8, isLast: true),
            piece("tw", size: 7, isLast: true),
            piece("two", size: 7, isLast: false),
            piece("", size: 7, isLast: false),
        ] {
            #expect(throws: HavenRequestError.self) { try part.add(wrong) }
        }
        try part.add(piece("two", size: 7, isLast: true))

        #expect(try part.finish().size == 7)
    }

    @Test func aFileThatIsTooLargeIsRefused() throws {
        let files = OpenedFiles(folder: folder)
        defer { files.removeAll() }
        let first = piece("one", size: ReadFile.largestFile + 1, isLast: false)
        var part = try files.start(first)

        #expect(throws: HavenRequestError.self) { try part.add(first) }
    }

    @Test(arguments: [
        ("User.php", "User.php"), (".env", ".env"), ("plan (2).md", "plan (2).md"), ("../../x", "....x"), ("..", "file"), (".", "file"), ("", "file"), ("a\nb\0.txt", "ab.txt"),
        ("invoice\u{202E}fdp.app", "invoicefdp.app"),
    ])
    func theNameStaysInItsFolder(given: String, name: String) {
        #expect(OpenedFiles.safeName(given) == name)
    }

    @Test(arguments: [(0, "0 bytes"), (3_000, "3 KB"), (1_200_000, "1.2 MB")])
    func theSizeIsAsInFinder(size: Int, text: String) {
        #expect(size.asFileSize.replacing(",", with: ".") == text)
    }
}
