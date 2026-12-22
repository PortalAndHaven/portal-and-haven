import Foundation
import Synchronization
import Testing
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenWire

struct ReceivedFilesTests {
    private final class Client {}

    private let folder = FileManager.default.temporaryDirectory.appending(path: "received-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let client = Client()
    private let session = SessionID.random()

    private var folderOfTheSession: URL {
        folder(of: session)
    }

    private func folder(of session: SessionID) -> URL {
        folder.appending(path: session.rawValue, directoryHint: .isDirectory)
    }

    private func piece(_ text: String, of file: UUID = UUID(), name: String = "image.png", isLast: Bool = true) -> StoreFile {
        StoreFile(request: 1, file: file, name: name, bytes: Data(text.utf8), isLast: isLast)
    }

    private func names(in folder: URL? = nil) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: (folder ?? folderOfTheSession).path(percentEncoded: false))) ?? []).sorted()
    }

    private func storedFile(_ text: String = "text", for session: SessionID?, in files: ReceivedFiles) throws -> String {
        try #require(try files.take(piece(text), for: session, from: ObjectIdentifier(client)))
    }

    private func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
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

        let first = try files.take(piece("one ", of: file, isLast: false), for: session, from: ObjectIdentifier(client))
        let duringTheFile = names()
        let partPermissions = try duringTheFile.first.flatMap { try permissions(folderOfTheSession.appending(path: $0).path(percentEncoded: false)) }
        let path = try #require(try files.take(piece("two", of: file), for: session, from: ObjectIdentifier(client)))

        #expect(first == nil)
        #expect(duringTheFile.count == 1)
        #expect(duringTheFile.allSatisfy(ReceivedFileName.isOfAPart))
        #expect(partPermissions == 0o600)
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "one two")
        #expect(path.hasPrefix(folderOfTheSession.path(percentEncoded: false)))
        #expect(names() == [URL(filePath: path).lastPathComponent])
        #expect(try permissions(path) == 0o600)
        #expect(try permissions(folder.path(percentEncoded: false)) == 0o700)
        #expect(try permissions(folderOfTheSession.path(percentEncoded: false)) == 0o700)
    }

    @Test func aFolderWithOtherPermissionsIsClosedAgain() throws {
        defer { cleanUp() }
        try FileManager.default.createDirectory(at: folderOfTheSession, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])

        _ = try ReceivedFiles(folder: folder).take(piece("text"), for: session, from: ObjectIdentifier(client))

        #expect(try permissions(folder.path(percentEncoded: false)) == 0o700)
        #expect(try permissions(folderOfTheSession.path(percentEncoded: false)) == 0o700)
    }

    @Test func anEmptyFileIsAFile() throws {
        defer { cleanUp() }

        let path = try #require(try ReceivedFiles(folder: folder).take(piece(""), for: session, from: ObjectIdentifier(client)))

        #expect(try Data(contentsOf: URL(filePath: path)).isEmpty)
    }

    @Test func eachNameStaysInsideTheFolder() throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        let given = ["../../outside.txt", "/etc/passwd", "..", "", "a\u{0}b", "/\u{301}x", String(repeating: "n", count: 9000)]

        let paths = try given.map { try #require(try files.take(piece("text", name: $0), for: session, from: ObjectIdentifier(client))) }

        #expect(names().count == given.count)
        #expect(Set(paths.map { URL(filePath: $0).lastPathComponent }) == Set(names()))
    }

    @Test func thePartOfAFileGoesAwayWithItsConnectionAndTheOtherFilesStay() throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        let other = Client()
        let othersFile = UUID()
        let complete = try #require(try files.take(piece("complete"), for: session, from: ObjectIdentifier(client)))
        _ = try files.take(piece("part", isLast: false), for: session, from: ObjectIdentifier(client))
        _ = try files.take(piece("of the ", of: othersFile, isLast: false), for: session, from: ObjectIdentifier(other))

        files.forget(ObjectIdentifier(client))
        let left = names()
        let othersPath = try #require(try files.take(piece("other", of: othersFile), for: session, from: ObjectIdentifier(other)))

        #expect(left.count == 2)
        #expect(left.contains(URL(filePath: complete).lastPathComponent))
        #expect(try String(contentsOfFile: othersPath, encoding: .utf8) == "of the other")
    }

    @Test func theSameIdOfTwoClientsIsNotTheSameFile() throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        let other = Client()
        let file = UUID()
        _ = try files.take(piece("mine", of: file, isLast: false), for: session, from: ObjectIdentifier(client))

        let othersPath = try #require(try files.take(piece("other", of: file), for: session, from: ObjectIdentifier(other)))

        #expect(try String(contentsOfFile: othersPath, encoding: .utf8) == "other")
    }

    @Test func aClientThatStopsLeavesNothing() throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        let file = UUID()
        _ = try files.take(piece("part", of: file, isLast: false), for: session, from: ObjectIdentifier(client))

        let path = try files.take(StoreFile(request: 2, file: file, name: "image.png", bytes: Data(), isLast: true, isStopped: true), for: session, from: ObjectIdentifier(client))

        #expect(path == nil)
        #expect(names() == [])
    }

    @Test func aFileOfMoreThanFiftyMegabytesIsRefusedAndLeavesNothing() throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        let file = UUID()
        let full = Data(count: StoreFile.largestPiece)
        let next = { (bytes: Data, isLast: Bool) in
            try files.take(StoreFile(request: 1, file: file, name: "large.bin", bytes: bytes, isLast: isLast), for: session, from: ObjectIdentifier(client))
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

        #expect(throws: ReceivedFileError.notStored) { try files.take(large, for: session, from: ObjectIdentifier(client)) }
        #expect(names() == [])
    }

    @Test func aClientSendsAFewFilesAtTheSameTimeAndOneMoreIsRefused() throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        let open = (0..<ReceivedFiles.mostAtTheSameTime).map { _ in UUID() }
        for file in open {
            _ = try files.take(piece("a", of: file, isLast: false), for: session, from: ObjectIdentifier(client))
        }

        #expect(throws: ReceivedFileError.tooManyAtTheSameTime) { try files.take(piece("b"), for: session, from: ObjectIdentifier(client)) }
        #expect(try files.take(piece("b"), for: session, from: ObjectIdentifier(Client())) != nil)
        #expect(try files.take(piece("c", of: open[0]), for: session, from: ObjectIdentifier(client)) != nil)
        #expect(try files.take(piece("b"), for: session, from: ObjectIdentifier(client)) != nil)
    }

    // MARK: - The folder of a session

    @Test func eachSessionHasAFolderOfItsOwn() throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        let other = SessionID.random()

        let mine = try storedFile(for: session, in: files)
        let others = try storedFile(for: other, in: files)

        #expect(names(in: folder) == [session.rawValue, other.rawValue].sorted())
        #expect(names() == [URL(filePath: mine).lastPathComponent])
        #expect(names(in: folder(of: other)) == [URL(filePath: others).lastPathComponent])
    }

    @Test func onlyTheFirstPieceNeedsTheSession() throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        let file = UUID()
        _ = try files.take(piece("one ", of: file, isLast: false), for: session, from: ObjectIdentifier(client))

        let path = try files.take(piece("two", of: file), for: { throw StateError.sessionNotFound }(), from: ObjectIdentifier(client))

        #expect(try path.map { try String(contentsOfFile: $0, encoding: .utf8) } == "one two")
    }

    @Test func aFileOfAnUnknownSessionLeavesNothing() throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)

        #expect(throws: StateError.sessionNotFound) {
            try files.take(piece("text"), for: { throw StateError.sessionNotFound }(), from: ObjectIdentifier(client))
        }
        #expect(!exists(folder.path(percentEncoded: false)))
    }

    @Test func aStoppedFileLeavesNoEmptyFolderAndKeepsTheOtherFiles() throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        let first = UUID()
        let second = UUID()
        let stop = { (file: UUID) in
            _ = try files.take(StoreFile(request: 2, file: file, name: "", bytes: Data(), isLast: true, isStopped: true), for: session, from: ObjectIdentifier(client))
        }

        _ = try files.take(piece("part", of: first, isLast: false), for: session, from: ObjectIdentifier(client))
        try stop(first)
        let afterTheOnlyFile = exists(folderOfTheSession.path(percentEncoded: false))
        let complete = try storedFile(for: session, in: files)
        _ = try files.take(piece("part", of: second, isLast: false), for: session, from: ObjectIdentifier(client))
        try stop(second)

        #expect(!afterTheOnlyFile)
        #expect(names() == [URL(filePath: complete).lastPathComponent])
    }

    @Test func theFolderHasFilesOnlyWhenACompleteFileIsInIt() throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        let file = UUID()

        let before = files.folderWithFiles(of: session)
        _ = try files.take(piece("part", of: file, isLast: false), for: session, from: ObjectIdentifier(client))
        try Data().write(to: folderOfTheSession.appending(path: ".DS_Store"))
        let duringTheFile = files.folderWithFiles(of: session)
        _ = try files.take(piece("", of: file), for: session, from: ObjectIdentifier(client))

        #expect(before == nil)
        #expect(duringTheFile == nil)
        #expect(files.folderWithFiles(of: session).map { "\($0)/" } == folderOfTheSession.path(percentEncoded: false))
    }

    // MARK: - The removal

    private static let hour: TimeInterval = 60 * 60
    private static let day: TimeInterval = 24 * hour

    @Test(arguments: [
        (FileRemoval.afterOneHour, hour),
        (.afterFourHours, 4 * hour),
        (.afterEightHours, 8 * hour),
        (.afterTwelveHours, 12 * hour),
        (.afterOneDay, day),
        (.afterThreeDays, 3 * day),
        (.afterSevenDays, 7 * day),
        (.afterFourteenDays, 14 * day),
        (.afterThirtyDays, 30 * day),
    ])
    func theFilesGoWhenTheTimeAfterTheEndIsOver(removal: FileRemoval, time: TimeInterval) throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        let path = try storedFile(for: session, in: files)
        let end = Date.now

        let atTheEnd = files.removeOld(after: removal, running: [], now: end)
        let shortlyBefore = files.removeOld(after: removal, running: [], now: end.addingTimeInterval(time - 60))
        let wasThere = exists(path)
        let after = files.removeOld(after: removal, running: [], now: end.addingTimeInterval(time + 1))

        #expect(atTheEnd == [])
        #expect(shortlyBefore == [])
        #expect(wasThere)
        #expect(after == [session])
        #expect(names(in: folder) == [])
    }

    @Test func rightAwayRemovesTheFilesAtTheSecondCheckAfterTheEnd() throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        let path = try storedFile(for: session, in: files)

        let first = files.removeOld(after: .rightAway, running: [])
        let wasThere = exists(path)
        let second = files.removeOld(after: .rightAway, running: [])

        #expect(first == [])
        #expect(wasThere)
        #expect(second == [session])
        #expect(!exists(path))
    }

    @Test func neverKeepsTheFilesAndTheTimeOfTheEnd() throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        let path = try storedFile(for: session, in: files)
        let end = Date.now
        _ = files.removeOld(after: .never, running: [], now: end)

        let afterTenYears = files.removeOld(after: .never, running: [], now: end.addingTimeInterval(3650 * Self.day))
        let wasThere = exists(path)
        let afterANewChoice = files.removeOld(after: .afterSevenDays, running: [], now: end.addingTimeInterval(8 * Self.day))

        #expect(afterTenYears == [])
        #expect(wasThere)
        #expect(afterANewChoice == [session])
    }

    @Test(arguments: FileRemoval.allCases)
    func theFilesOfARunningSessionStay(removal: FileRemoval) throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        let path = try storedFile(for: session, in: files)
        try setAge(100 * Self.day, of: path)

        let removed = [0, 1, 100].flatMap { days in
            files.removeOld(after: removal, running: [session], now: .now.addingTimeInterval(days * Self.day))
        }

        #expect(removed == [])
        #expect(exists(path))
    }

    // "Continue session" uses the folder again. The time starts at the next end.
    @Test func aSessionThatRunsAgainStartsTheTimeAgain() throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        let path = try storedFile(for: session, in: files)
        let firstEnd = Date.now
        let secondEnd = firstEnd.addingTimeInterval(6 * Self.day)
        _ = files.removeOld(after: .afterSevenDays, running: [], now: firstEnd)
        _ = files.removeOld(after: .afterSevenDays, running: [session], now: firstEnd.addingTimeInterval(Self.day))
        _ = files.removeOld(after: .afterSevenDays, running: [], now: secondEnd)

        let sevenDaysAfterTheFirstEnd = files.removeOld(after: .afterSevenDays, running: [], now: firstEnd.addingTimeInterval(8 * Self.day))
        let wasThere = exists(path)
        let sevenDaysAfterTheSecondEnd = files.removeOld(after: .afterSevenDays, running: [], now: secondEnd.addingTimeInterval(8 * Self.day))

        #expect(sevenDaysAfterTheFirstEnd == [])
        #expect(wasThere)
        #expect(sevenDaysAfterTheSecondEnd == [session])
    }

    // Finder changes the date of a folder that the user looks at.
    @Test func aChangeInTheFolderDoesNotStartTheTimeAgain() throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        _ = try storedFile(for: session, in: files)
        _ = files.removeOld(after: .afterOneHour, running: [], now: .now.addingTimeInterval(-2 * Self.hour))

        try Data().write(to: folderOfTheSession.appending(path: ".DS_Store"))

        #expect(files.removeOld(after: .afterOneHour, running: []) == [session])
    }

    @Test func aNewStartOfHavenKeepsTheTimeOfTheEnd() throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        _ = try storedFile(for: session, in: files)
        _ = files.removeOld(after: .afterOneHour, running: [], now: .now.addingTimeInterval(-2 * Self.hour))

        let restarted = ReceivedFiles(folder: folder)
        restarted.removePartsOfTheRunBefore()

        #expect(restarted.removeOld(after: .afterOneHour, running: []) == [session])
    }

    @Test func theStartOfHavenRemovesEachPartAndKeepsTheFiles() throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        let other = SessionID.random()
        let complete = try storedFile(for: session, in: files)
        try FileManager.default.createDirectory(at: folder(of: other), withIntermediateDirectories: true)
        for folder in [folderOfTheSession, folder(of: other)] {
            try Data("part".utf8).write(to: folder.appending(path: ReceivedFileName.ofAPart()))
        }

        ReceivedFiles(folder: folder).removePartsOfTheRunBefore()

        #expect(names() == [URL(filePath: complete).lastPathComponent])
        #expect(names(in: folder) == [session.rawValue])
    }

    // A person can put a file, a folder or a link there. Haven removes only what it made.
    @Test func theRemovalLeavesWhatHavenDidNotMake() throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        let elsewhere = folder.appending(path: "my folder", directoryHint: .isDirectory)
        let file = elsewhere.appending(path: "file")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try Data("text".utf8).write(to: file)
        try Data("text".utf8).write(to: folder.appending(path: "notes.txt"))
        try FileManager.default.createSymbolicLink(at: folderOfTheSession, withDestinationURL: elsewhere)

        files.removePartsOfTheRunBefore()
        for _ in 0..<2 {
            #expect(files.removeOld(after: .rightAway, running: []) == [])
        }

        #expect(names(in: folder) == ["my folder", "notes.txt", session.rawValue].sorted())
        #expect(names(in: elsewhere) == ["file"])
    }

    // MARK: - Portal of before the folders

    @Test(arguments: [
        (FileRemoval.rightAway, day),
        (.afterOneHour, day),
        (.afterSevenDays, 7 * day),
    ])
    func aFileWithoutASessionStaysForADayOrForTheTimeOfTheSetting(removal: FileRemoval, time: TimeInterval) throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        let old = try storedFile("old", for: nil, in: files)
        let recent = try storedFile("recent", for: nil, in: files)
        try setAge(time + 60, of: old)
        try setAge(time - 60, of: recent)

        let removed = files.removeOld(after: removal, running: [])

        #expect(removed == [])
        #expect(names(in: folder) == ["other"])
        #expect(!exists(old))
        #expect(exists(recent))
    }

    @Test func aFileWithoutASessionStaysWithNever() throws {
        defer { cleanUp() }
        let files = ReceivedFiles(folder: folder)
        let path = try storedFile(for: nil, in: files)
        try setAge(3650 * Self.day, of: path)

        _ = files.removeOld(after: .never, running: [])

        #expect(exists(path))
    }

    // MARK: - A file that cannot be written

    @Test func aFileThatCannotBeWrittenGivesATextAndALogLineWithNoNameAndNoPath() throws {
        let blocked = FileManager.default.temporaryDirectory.appending(path: "blocked-\(UUID().uuidString)")
        try Data("a file in the place of the folder".utf8).write(to: blocked)
        defer { try? FileManager.default.removeItem(at: blocked) }
        let lines = Mutex<[String]>([])
        let files = ReceivedFiles(folder: blocked) { line in lines.withLock { $0.append(line) } }

        #expect(throws: ReceivedFileError.notStored) {
            try files.take(piece("secret text", name: "secret-name.png"), for: session, from: ObjectIdentifier(client))
        }

        let log = lines.withLock { $0 }
        #expect(log.count == 1)
        #expect(!log.joined().contains("secret"))
        #expect(!log.joined().contains(blocked.lastPathComponent))
    }
}
