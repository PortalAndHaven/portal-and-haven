import Foundation
import Synchronization
import Testing
@testable import HavenDaemon
@testable import HavenWire

struct ReceivedFilesTests {
    private final class Client {}

    private let folder = FileManager.default.temporaryDirectory.appending(path: "received-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let client = Client()

    private func piece(_ text: String, of file: UUID = UUID(), name: String = "image.png", isLast: Bool = true) -> StoreFile {
        StoreFile(request: 1, file: file, name: name, bytes: Data(text.utf8), isLast: isLast)
    }

    private func names() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []).sorted()
    }

    private func permissions(_ path: String) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
    }

    private func setAge(_ age: TimeInterval, of path: String) throws {
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-age)], ofItemAtPath: path)
    }

    private func cleanUp() {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - The name

    @Test(arguments: [
        ("image.png", "image", "png"),
        ("/Users/someone/Desktop/image.png", "image", "png"),
        ("../../.ssh/authorized_keys", "authorized_keys", nil),
        ("..", "file", nil),
        (".", "file", nil),
        ("", "file", nil),
        ("   ", "file", nil),
        ("folder/", "file", nil),
        ("a/..", "file", nil),
        (".zshrc", "zshrc", nil),
        ("...png", "png", nil),
        (". .hidden.txt", "hidden", "txt"),
        ("a\u{0}b\nc\u{1B}[31m.txt", "abc[31m", "txt"),
        ("invoice\u{202E}gnp.exe", "invoicegnp", "exe"),
        ("line\u{2028}two.txt", "linetwo", "txt"),
        ("My notes (2).txt", "My notes (2)", "txt"),
        ("café 日本.jpeg", "café 日本", "jpeg"),
        ("archive.tar.gz", "archive.tar", "gz"),
        ("Notes of 3.12 with Tim", "Notes of 3.12 with Tim", nil),
        ("ends with a dot.", "ends with a dot.", nil),
    ] as [(String, String, String?)])
    func aGivenNameBecomesASafeName(given: String, base: String, fileExtension: String?) {
        let name = ReceivedFileName(given)

        #expect(name.base == base)
        #expect(name.fileExtension == fileExtension)
    }

    // "/" with an accent after it is one character of Swift that is not "/". The same holds for ".".
    @Test func aSlashOrADotWithAnAccentAfterItIsStillASlashOrADot() {
        let withASlash = ReceivedFileName("..\u{301}/..\u{301}/etc/\u{301}passwd").withRandomCharacters()
        let withADot = ReceivedFileName(".\u{301}hidden").withRandomCharacters()

        #expect(!withASlash.utf8.contains(UInt8(ascii: "/")))
        #expect(withADot.utf8.first != UInt8(ascii: "."))
    }

    @Test func aVeryLongNameFitsInOneNameOfMacOS() {
        let long = ReceivedFileName(String(repeating: "日本", count: 5000) + ".png")
        let accents = ReceivedFileName("a" + String(repeating: "\u{301}", count: 5000) + ".png")
        let longExtension = ReceivedFileName("a." + String(repeating: "b", count: 5000))

        #expect(long.fileExtension == "png")
        for name in [long, accents, longExtension] {
            #expect(name.withRandomCharacters().utf8.count <= 130)
        }
    }

    @Test func theEightRandomCharactersComeBeforeTheExtension() throws {
        let image = ReceivedFileName("image.png").withRandomCharacters()
        let other = ReceivedFileName("image.png").withRandomCharacters()
        let withoutAnExtension = ReceivedFileName("Makefile").withRandomCharacters()

        #expect(image.wholeMatch(of: /image-[0-9a-f]{8}\.png/) != nil)
        #expect(withoutAnExtension.wholeMatch(of: /Makefile-[0-9a-f]{8}/) != nil)
        #expect(image != other)
    }

    // MARK: - The files

    @Test func theFileHasItsBytesInAFolderThatOnlyTheUserCanOpen() throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        let file = UUID()

        let first = try files.take(piece("one ", of: file, isLast: false), from: ObjectIdentifier(client))
        let duringTheFile = names()
        let partPermissions = try duringTheFile.first.flatMap { try permissions(folder.appending(path: $0).path(percentEncoded: false)) }
        let path = try #require(try files.take(piece("two", of: file), from: ObjectIdentifier(client)))

        #expect(first == nil)
        #expect(duringTheFile.count == 1)
        #expect(duringTheFile.allSatisfy(ReceivedFileName.isOfAPart))
        #expect(partPermissions == 0o600)
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "one two")
        #expect(path.hasPrefix(folder.path(percentEncoded: false)))
        #expect(names() == [URL(filePath: path).lastPathComponent])
        #expect(try permissions(path) == 0o600)
        #expect(try permissions(folder.path(percentEncoded: false)) == 0o700)
    }

    @Test func aFolderWithOtherPermissionsIsClosedAgain() throws {
        defer { cleanUp() }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])

        _ = try ReceivedFiles(folder: folder).take(piece("text"), from: ObjectIdentifier(client))

        #expect(try permissions(folder.path(percentEncoded: false)) == 0o700)
    }

    @Test func anEmptyFileIsAFile() throws {
        defer { cleanUp() }

        let path = try #require(try ReceivedFiles(folder: folder).take(piece(""), from: ObjectIdentifier(client)))

        #expect(try Data(contentsOf: URL(filePath: path)).isEmpty)
    }

    @Test func eachNameStaysInsideTheFolder() throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        let given = ["../../outside.txt", "/etc/passwd", "..", "", "a\u{0}b", "/\u{301}x", String(repeating: "n", count: 9000)]

        let paths = try given.map { try #require(try files.take(piece("text", name: $0), from: ObjectIdentifier(client))) }

        #expect(names().count == given.count)
        #expect(Set(paths.map { URL(filePath: $0).lastPathComponent }) == Set(names()))
    }

    @Test func thePartOfAFileGoesAwayWithItsConnectionAndTheOtherFilesStay() throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        let other = Client()
        let othersFile = UUID()
        let complete = try #require(try files.take(piece("complete"), from: ObjectIdentifier(client)))
        _ = try files.take(piece("part", isLast: false), from: ObjectIdentifier(client))
        _ = try files.take(piece("of the ", of: othersFile, isLast: false), from: ObjectIdentifier(other))

        files.forget(ObjectIdentifier(client))
        let left = names()
        let othersPath = try #require(try files.take(piece("other", of: othersFile), from: ObjectIdentifier(other)))

        #expect(left.count == 2)
        #expect(left.contains(URL(filePath: complete).lastPathComponent))
        #expect(try String(contentsOfFile: othersPath, encoding: .utf8) == "of the other")
    }

    @Test func theSameIdOfTwoClientsIsNotTheSameFile() throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        let other = Client()
        let file = UUID()
        _ = try files.take(piece("mine", of: file, isLast: false), from: ObjectIdentifier(client))

        let othersPath = try #require(try files.take(piece("other", of: file), from: ObjectIdentifier(other)))

        #expect(try String(contentsOfFile: othersPath, encoding: .utf8) == "other")
    }

    @Test func aClientThatStopsLeavesNothing() throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        let file = UUID()
        _ = try files.take(piece("part", of: file, isLast: false), from: ObjectIdentifier(client))

        let path = try files.take(StoreFile(request: 2, file: file, name: "image.png", bytes: Data(), isLast: true, isStopped: true), from: ObjectIdentifier(client))

        #expect(path == nil)
        #expect(names() == [])
    }

    @Test func aFileOfMoreThanFiftyMegabytesIsRefusedAndLeavesNothing() throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        let file = UUID()
        let full = Data(count: StoreFile.largestPiece)
        let next = { (bytes: Data, isLast: Bool) in
            try files.take(StoreFile(request: 1, file: file, name: "large.bin", bytes: bytes, isLast: isLast), from: ObjectIdentifier(client))
        }
        for _ in 0..<(StoreFile.largestFile / StoreFile.largestPiece) {
            _ = try next(full, false)
        }
        let rest = StoreFile.largestFile % StoreFile.largestPiece
        _ = try next(Data(count: rest), false)

        #expect(throws: ReceivedFileError.tooLarge) { try next(Data(count: 1), true) }
        #expect(names() == [])
    }

    @Test func aPieceThatIsTooLargeIsRefusedAndLeavesNothing() throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        let large = StoreFile(request: 1, file: UUID(), name: "large.bin", bytes: Data(count: StoreFile.largestPiece + 1), isLast: true)

        #expect(throws: ReceivedFileError.notStored) { try files.take(large, from: ObjectIdentifier(client)) }
        #expect(names() == [])
    }

    @Test func aClientSendsAFewFilesAtTheSameTimeAndOneMoreIsRefused() throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        let open = (0..<ReceivedFiles.mostAtTheSameTime).map { _ in UUID() }
        for file in open {
            _ = try files.take(piece("a", of: file, isLast: false), from: ObjectIdentifier(client))
        }

        #expect(throws: ReceivedFileError.tooManyAtTheSameTime) { try files.take(piece("b"), from: ObjectIdentifier(client)) }
        #expect(try files.take(piece("b"), from: ObjectIdentifier(Client())) != nil)
        #expect(try files.take(piece("c", of: open[0]), from: ObjectIdentifier(client)) != nil)
        #expect(try files.take(piece("b"), from: ObjectIdentifier(client)) != nil)
    }

    @Test func aNewFileRemovesTheFilesOfMoreThanADayAgo() throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        let old = try #require(try files.take(piece("old"), from: ObjectIdentifier(client)))
        let recent = try #require(try files.take(piece("recent"), from: ObjectIdentifier(client)))
        try setAge(24 * 60 * 60 + 60, of: old)
        try setAge(23 * 60 * 60, of: recent)

        let new = try #require(try files.take(piece("new"), from: ObjectIdentifier(client)))

        #expect(names() == [recent, new].map { URL(filePath: $0).lastPathComponent }.sorted())
    }

    @Test func theStartOfHavenRemovesTheOldFilesAndEachPart() throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        let old = try #require(try files.take(piece("old"), from: ObjectIdentifier(client)))
        let recent = try #require(try files.take(piece("recent"), from: ObjectIdentifier(client)))
        try setAge(24 * 60 * 60 + 60, of: old)
        try Data("part".utf8).write(to: folder.appending(path: ReceivedFileName.ofAPart()))

        ReceivedFiles(folder: folder).cleanUpAtTheStart()

        #expect(names() == [URL(filePath: recent).lastPathComponent])
    }

    // A person can put a folder or a link there. Haven removes only what it made.
    @Test func theCleanUpLeavesAFolderAndALink() throws {
        defer { cleanUp() }
        let inside = folder.appending(path: "folder", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        try setAge(48 * 60 * 60, of: inside.path(percentEncoded: false))
        try FileManager.default.createSymbolicLink(at: folder.appending(path: "link"), withDestinationURL: inside)

        ReceivedFiles(folder: folder).cleanUpAtTheStart()

        #expect(names() == ["folder", "link"])
    }

    @Test func aFileThatCannotBeWrittenGivesATextAndALogLineWithNoNameAndNoPath() throws {
        let blocked = FileManager.default.temporaryDirectory.appending(path: "blocked-\(UUID().uuidString)")
        try Data("a file in the place of the folder".utf8).write(to: blocked)
        defer { try? FileManager.default.removeItem(at: blocked) }
        let lines = Mutex<[String]>([])
        let files = ReceivedFiles(folder: blocked) { line in lines.withLock { $0.append(line) } }

        #expect(throws: ReceivedFileError.notStored) {
            try files.take(piece("secret text", name: "secret-name.png"), from: ObjectIdentifier(client))
        }

        let log = lines.withLock { $0 }
        #expect(log.count == 1)
        #expect(!log.joined().contains("secret"))
        #expect(!log.joined().contains(blocked.lastPathComponent))
    }
}
