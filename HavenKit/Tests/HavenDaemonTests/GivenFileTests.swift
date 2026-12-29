import Darwin
import Foundation
import HavenTestSupport
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenWire

// The way of a file from the Mac with Haven to Portal, through the real daemon.
struct GivenFileTests {
    private let session = SessionID("abcdefgh")!

    private func given(_ path: String, in folder: String, home: String = "/nothing", program: pid_t? = nil) -> GivenFile {
        GivenFile(path: path, program: program, folderOfTheSession: folder, home: home)
    }

    private func read(_ path: String, in folder: String, home: String = "/nothing", offset: Int = 0, version: String? = nil, onlyPath: Bool? = nil) throws -> LinkFilePiece {
        try given(path, in: folder, home: home).piece(ReadFile(request: 1, session: session, path: path, offset: offset, version: version, onlyPath: onlyPath))
    }

    private func write(_ text: String, to path: String) throws {
        try Data(text.utf8).write(to: URL(filePath: path))
    }

    private func bytes(_ count: Int) -> Data {
        Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 / 251) })
    }

    // MARK: - One piece

    @Test func eachFormOfAPathFindsItsFile() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let folder = try haven.folder("My shop")
        try write("text", to: "\(folder)/plan (2).md")

        for path in ["\(folder)/plan (2).md", "plan (2).md", "./plan (2).md", "../My shop/plan (2).md"] {
            let piece = try read(path, in: folder)
            #expect(piece.name == "plan (2).md")
            #expect(String(decoding: piece.bytes, as: UTF8.self) == "text")
            #expect(piece.isLast)
            #expect(piece.size == 4)
        }
        #expect(try read("~/plan (2).md", in: "/nothing", home: folder).bytes == Data("text".utf8))
        #expect(try read("plan (2).md", in: folder).path == "\(folder)/plan (2).md")
        #expect(try read("../My shop/plan (2).md", in: folder).path == haven.physicalPath(of: "\(folder)/plan (2).md"))
    }

    @Test func aLinkGivesTheFileBehindIt() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let folder = try haven.folder("shop")
        try write("text", to: "\(folder)/real.txt")
        try FileManager.default.createSymbolicLink(atPath: "\(folder)/link.txt", withDestinationPath: "real.txt")
        try FileManager.default.createSymbolicLink(atPath: "\(folder)/dead.txt", withDestinationPath: "nothing.txt")
        try FileManager.default.createSymbolicLink(atPath: "\(folder)/folder.txt", withDestinationPath: folder)

        #expect(try read("link.txt", in: folder).bytes == Data("text".utf8))
        #expect(try read("link.txt", in: folder).name == "link.txt")
        #expect(throws: FileReadError.notFound) { try read("dead.txt", in: folder) }
        #expect(throws: FileReadError.folder) { try read("folder.txt", in: folder) }
    }

    @Test func onlyARegularFileThatHavenMayReadComes() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let folder = try haven.folder("shop")
        try write("secret", to: "\(folder)/secret.txt")
        chmod("\(folder)/secret.txt", 0)
        mkfifo("\(folder)/pipe", 0o600)
        FileManager.default.createFile(atPath: "\(folder)/large.bin", contents: nil)
        truncate("\(folder)/large.bin", off_t(ReadFile.largestFile + 1))
        FileManager.default.createFile(atPath: "\(folder)/fits.bin", contents: nil)
        truncate("\(folder)/fits.bin", off_t(ReadFile.largestFile))

        #expect(throws: FileReadError.notFound) { try read("nothing.txt", in: folder) }
        #expect(throws: FileReadError.notFound) { try read("", in: folder) }
        #expect(throws: FileReadError.notFound) { try read("secret.txt\0.png", in: folder) }
        #expect(throws: FileReadError.notFound) { try read("secret.txt/x", in: folder) }
        #expect(throws: FileReadError.notFound) { try read(String(repeating: "x", count: 5000), in: folder) }
        #expect(throws: FileReadError.folder) { try read(folder, in: folder) }
        #expect(throws: FileReadError.folder) { try read("~", in: folder, home: folder) }
        #expect(throws: FileReadError.notAllowed) { try read("secret.txt", in: folder) }
        #expect(throws: FileReadError.noRegularFile) { try read("pipe", in: folder) }
        #expect(throws: FileReadError.noRegularFile) { try read("/dev/null", in: folder) }
        #expect(throws: FileReadError.tooLarge) { try read("large.bin", in: folder) }
        #expect(try read("fits.bin", in: folder).bytes.count == ReadFile.largestPiece)
    }

    @Test func theLastPieceSaysSo() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let folder = try haven.folder("shop")
        let content = bytes(ReadFile.largestPiece + 3)
        try content.write(to: URL(filePath: "\(folder)/a.bin"))
        try write("", to: "\(folder)/empty.txt")

        let first = try read("a.bin", in: folder)
        let second = try read("a.bin", in: folder, offset: ReadFile.largestPiece, version: first.version)
        let empty = try read("empty.txt", in: folder)

        #expect(!first.isLast)
        #expect(second.isLast)
        #expect(first.path != nil)
        #expect(second.path == nil)
        #expect(first.bytes + second.bytes == content)
        #expect(empty.isLast)
        #expect(empty.bytes.isEmpty)
    }

    @Test func aFileThatChangedGivesNoSecondPiece() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let folder = try haven.folder("shop")
        let path = "\(folder)/a.bin"
        let content = bytes(ReadFile.largestPiece + 3)
        try content.write(to: URL(filePath: path))
        let first = try read("a.bin", in: folder)
        func second() throws -> LinkFilePiece {
            try read("a.bin", in: folder, offset: ReadFile.largestPiece, version: first.version)
        }

        // The same size, in the same file.
        let handle = try FileHandle(forWritingTo: URL(filePath: path))
        try handle.write(contentsOf: Data("other".utf8))
        try handle.close()
        #expect(throws: FileReadError.changed) { try second() }
        // A new file in its place.
        try content.write(to: URL(filePath: path), options: .atomic)
        #expect(throws: FileReadError.changed) { try second() }
        try FileManager.default.removeItem(atPath: path)
        #expect(throws: FileReadError.notFound) { try second() }
    }

    @Test(arguments: [-1, 5, Int.max, Int.min])
    func aPlaceOutsideTheFileIsRefused(offset: Int) throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let folder = try haven.folder("shop")
        try write("text", to: "\(folder)/a.txt")

        #expect(throws: FileReadError.changed) { try read("a.txt", in: folder, offset: offset) }
    }

    // Portal on the Mac with Haven opens the file itself, so there is no limit.
    @Test func theRequestForOnlyThePathWorksForAFolderAndForEachSize() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let folder = try haven.folder("shop")
        FileManager.default.createFile(atPath: "\(folder)/large.bin", contents: nil)
        truncate("\(folder)/large.bin", off_t(ReadFile.largestFile + 1))

        let large = try read("large.bin", in: folder, onlyPath: true)

        #expect(large.path == "\(folder)/large.bin")
        #expect(large.bytes.isEmpty)
        #expect(try read(folder, in: folder, onlyPath: true).path == folder)
        #expect(throws: FileReadError.notFound) { try read("nothing", in: folder, onlyPath: true) }
    }

    // MARK: - Through the daemon

    private func connected(_ connection: HavenConnection, _ haven: TestHaven) throws {
        let snapshots = Recorder<HavenSnapshot>()
        connection.onChange = { snapshots.add($0) }
        connection.start()
        #expect(try haven.wait { snapshots.last?.isLoaded == true })
        #expect(snapshots.last?.givesFiles == true)
    }

    private func openedFiles(_ haven: TestHaven) -> OpenedFiles {
        OpenedFiles(folder: URL(filePath: haven.file("opened"), directoryHint: .isDirectory))
    }

    private func left(_ haven: TestHaven) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: haven.file("opened"))) ?? []
    }

    @Test func aPairedDeviceOpensAFileOfTheSession() async throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let paired = try test.pair()
        let connection = HavenConnection(route: paired.route, name: "iPhone", device: .iPhone, retryDelay: 0.2)
        defer { connection.stop() }
        try connected(connection, test.haven)
        let folder = try test.haven.folder("shop")
        let content = bytes(900_000)
        try content.write(to: URL(filePath: "\(folder)/image (1).png"))
        let project = try #require(try await connection.addProject(name: "Shop", folder: folder))
        let session = try #require(try await connection.startSession(in: project, program: .terminal, size: test.haven.size))

        let file = try await connection.open("image (1).png", of: session, into: openedFiles(test.haven))
        let opened = try Data(contentsOf: file.url)
        file.remove()

        #expect(opened == content)
        #expect(file.name == "image (1).png")
        #expect(file.size == 900_000)
        #expect(left(test.haven) == [])
    }

    @Test func aRelativePathFollowsTheProgramAndThenTheFolderOfTheSession() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let connection = HavenConnection(socket: haven.paths.daemonSocket, client: .portal, name: "test", retryDelay: 0.2)
        defer { connection.stop() }
        try connected(connection, haven)
        let folder = try haven.folder("shop")
        let inside = try haven.folder("shop/inside")
        let deeper = try haven.folder("shop/inside/deeper")
        try write("of the session", to: "\(folder)/a.txt")
        try write("of the session", to: "\(folder)/only.txt")
        try write("of the shell", to: "\(inside)/a.txt")
        try write("of the program", to: "\(deeper)/a.txt")
        let project = try #require(try await connection.addProject(name: "Shop", folder: folder))
        let session = try #require(try await connection.startSession(in: project, program: .terminal, size: haven.size))
        func text(_ path: String) async throws -> String {
            let file = try await connection.open(path, of: session, into: openedFiles(haven))
            defer { file.remove() }
            return try String(contentsOf: file.url, encoding: .utf8)
        }

        let atTheStart = try await text("a.txt")
        try haven.type("cd inside; touch \(haven.file("ready"))\r", in: session)
        #expect(try haven.wait { haven.text(in: haven.file("ready")) != nil })
        let afterCd = try await text("a.txt")
        // The program in front has a folder of its own, as Claude Code in a shell can have.
        try haven.type("sh -c 'cd deeper; touch \(haven.file("deep")); sleep 30'\r", in: session)
        #expect(try haven.wait { haven.text(in: haven.file("deep")) != nil })
        let ofTheProgram = try await text("a.txt")
        let onlyInTheSession = try await text("only.txt")

        #expect(atTheStart == "of the session")
        #expect(afterCd == "of the shell")
        #expect(ofTheProgram == "of the program")
        #expect(onlyInTheSession == "of the session")
    }

    @Test func thePageOfAnHTMLFileGetsOnlyTheFilesInItsFolder() async throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let paired = try test.pair()
        let connection = HavenConnection(route: paired.route, name: "iPhone", device: .iPhone, retryDelay: 0.2)
        defer { connection.stop() }
        try connected(connection, test.haven)
        let folder = try test.haven.folder("shop")
        _ = try test.haven.folder("shop/report/img")
        let image = bytes(ReadFile.largestPiece + 3)
        try image.write(to: URL(filePath: "\(folder)/report/img/logo.png"))
        try write("page", to: "\(folder)/report/index.html")
        try write("", to: "\(folder)/report/empty.css")
        try write("secret", to: "\(folder)/secret.png")
        try write("secret", to: "\(folder)/report/.env")
        for (link, target) in [("outside.png", "../secret.png"), ("hidden.css", ".env"), ("inside.png", "img/logo.png"), ("up", "..")] {
            try FileManager.default.createSymbolicLink(atPath: "\(folder)/report/\(link)", withDestinationPath: target)
        }
        let project = try #require(try await connection.addProject(name: "Shop", folder: folder))
        let session = try #require(try await connection.startSession(in: project, program: .terminal, size: test.haven.size))
        let page = try await connection.open("report/index.html", of: session, into: openedFiles(test.haven))
        defer { page.remove() }
        let files = try #require(PageFolder(of: page, in: session, on: connection))
        func read(_ place: String) async throws -> Data {
            let pieces = Recorder<Data>()
            try await files.read(try #require(PageFile(place: place))) { pieces.add($0.bytes) }
            return pieces.all.reduce(Data(), +)
        }

        #expect(try await read("img/logo.png") == image)
        #expect(try await read("inside.png") == image)
        #expect(try await read("empty.css").isEmpty)
        for place in ["outside.png", "hidden.css", "up/secret.png"] {
            await #expect(throws: FileOpenError.notFound) { try await read(place) }
        }
        await #expect(throws: HavenRequestError.self) { try await read("nothing.png") }
    }

    @Test func portalOnTheSameMacGetsOnlyThePath() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let connection = HavenConnection(socket: haven.paths.daemonSocket, client: .portal, name: "test", retryDelay: 0.2)
        defer { connection.stop() }
        try connected(connection, haven)
        let folder = try haven.folder("shop")
        try write("text", to: "\(folder)/a.txt")
        let project = try #require(try await connection.addProject(name: "Shop", folder: folder))
        let session = try #require(try await connection.startSession(in: project, program: .terminal, size: haven.size))

        let path = try await connection.fullPath(of: "a.txt", in: session)

        #expect(haven.physicalPath(of: path) == haven.physicalPath(of: "\(folder)/a.txt"))
        await #expect(throws: HavenRequestError.failed("This file can't be found. It may have been moved or deleted.")) {
            try await connection.fullPath(of: "b.txt", in: session)
        }
    }

    // Its last screen can still show in Portal.
    @Test func aSessionThatCrashedStillGivesItsFiles() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let connection = HavenConnection(socket: haven.paths.daemonSocket, client: .portal, name: "test", retryDelay: 0.2)
        defer { connection.stop() }
        try connected(connection, haven)
        let folder = try haven.folder("shop")
        try write("text", to: "\(folder)/a.txt")
        let project = try #require(try await connection.addProject(name: "Shop", folder: folder))
        let session = try #require(try await connection.startSession(in: project, program: .terminal, size: haven.size))
        try haven.type("kill -SEGV $$\r", in: session)
        #expect(try haven.wait { haven.storedState()?.sessions.isEmpty == true })

        let file = try await connection.open("a.txt", of: session, into: openedFiles(haven))

        #expect(try String(contentsOf: file.url, encoding: .utf8) == "text")
        await #expect(throws: HavenRequestError.failed("This session no longer exists.")) {
            try await connection.open("a.txt", of: SessionID.random(), into: openedFiles(haven))
        }
    }

    @Test func aProblemGivesItsTextAndLeavesNoFile() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let connection = HavenConnection(socket: haven.paths.daemonSocket, client: .portal, name: "test", retryDelay: 0.2)
        defer { connection.stop() }
        try connected(connection, haven)
        let home = try #require(haven.storedState()?.projects.first)
        let session = try #require(try await connection.startSession(in: home.id, program: .terminal, size: haven.size))
        let folder = try haven.folder("shop")
        FileManager.default.createFile(atPath: "\(folder)/large.bin", contents: nil)
        truncate("\(folder)/large.bin", off_t(ReadFile.largestFile + 1))

        for (path, text) in [
            ("\(folder)/nothing.txt", "This file can't be found. It may have been moved or deleted."),
            (folder, "This is a folder. Only files can be opened."),
            ("\(folder)/large.bin", "This file is too large to open. The limit is 50 MB."),
        ] {
            await #expect(throws: HavenRequestError.failed(text)) {
                try await connection.open(path, of: session, into: openedFiles(haven))
            }
        }
        #expect(left(haven) == [])
    }

    @Test func aTaskThatIsCanceledStopsAndLeavesNoFile() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let connection = HavenConnection(socket: haven.paths.daemonSocket, client: .portal, name: "test", retryDelay: 0.2)
        defer { connection.stop() }
        try connected(connection, haven)
        let home = try #require(haven.storedState()?.projects.first)
        let session = try #require(try await connection.startSession(in: home.id, program: .terminal, size: haven.size))
        let path = haven.file("large.bin")
        FileManager.default.createFile(atPath: path, contents: nil)
        truncate(path, off_t(ReadFile.largestFile))

        for wait in [0, 1, 30] {
            let files = openedFiles(haven)
            let opening = Task { try await connection.open(path, of: session, into: files) }
            try await Task.sleep(for: .milliseconds(wait))
            opening.cancel()

            await #expect(throws: CancellationError.self) { try await opening.value }
            #expect(left(haven) == [])
        }
        let after = try await connection.open(path, of: session, into: openedFiles(haven))
        #expect(after.size == ReadFile.largestFile)
    }

    @Test func aConnectionThatIsLostGivesTheKnownText() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        let connection = HavenConnection(socket: haven.paths.daemonSocket, client: .portal, name: "test", retryDelay: 600)
        defer { connection.stop() }
        try connected(connection, haven)
        let home = try #require(haven.storedState()?.projects.first)
        let session = try #require(try await connection.startSession(in: home.id, program: .terminal, size: haven.size))
        let path = haven.file("large.bin")
        FileManager.default.createFile(atPath: path, contents: nil)
        truncate(path, off_t(ReadFile.largestFile))
        let files = openedFiles(haven)

        let opening = Task { try await connection.open(path, of: session, into: files) }
        #expect(try haven.wait { !left(haven).isEmpty })
        kill(daemon.processIdentifier, SIGKILL)

        await #expect(throws: HavenRequestError.offline) { try await opening.value }
        #expect(left(haven) == [])
        await #expect(throws: HavenRequestError.offline) { try await connection.open(path, of: session, into: files) }
        // The keeper of the session has no daemon anymore. `cleanUp` ends it.
    }

    // A device that waits for the user at the Mac has no control connection yet.
    @Test func aFileBeforeTheHelloClosesTheConnection() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let descriptor = try UnixSocket.connect(to: haven.paths.daemonSocket)
        defer { Descriptor.close(descriptor) }
        var decoder = LinkDecoder()

        try Descriptor.writeAll(descriptor, LinkFrame.encode(.readFile(ReadFile(request: 1, session: session, path: "/etc/hosts"))))

        #expect(throws: ConnectionError.closed) {
            try SocketReading.nextMessage(from: descriptor, &decoder, timeout: 5000)
        }
    }
}
