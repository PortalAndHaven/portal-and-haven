import Darwin
import Foundation
import HavenTestSupport
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenWire

// The complete way of a file: from Portal, through the real daemon, to the folder on the Mac with
// Haven.
struct SentFileTests {
    // A Haven of before the files. It keeps each message that it gets after the start of the
    // connection. A real one would close the connection at a message type that it does not know.
    private final class OlderHaven: @unchecked Sendable {
        let paths = TestHome.make()
        private let listener: Int32
        private let lock = NSLock()
        private var messages: [LinkMessage] = []
        // In a run of all tests, an async test can wait more than ten seconds for a free thread.
        private static let longestWait: Int32 = 60_000

        init() throws {
            try paths.prepare()
            listener = try UnixSocket.listen(at: paths.daemonSocket)
            Thread.detachNewThread { [self] in serve() }
        }

        var requests: [LinkMessage] {
            lock.withLock { messages }
        }

        func cleanUp() {
            Descriptor.close(listener)
            try? FileManager.default.removeItem(at: paths.home)
        }

        private func serve() {
            guard Descriptor.waitUntilReadable(listener, milliseconds: Self.longestWait), let client = try? UnixSocket.accept(listener) else {
                return
            }
            defer { Descriptor.close(client) }
            var decoder = LinkDecoder()
            while let message = try? SocketReading.nextMessage(from: client, &decoder, timeout: Self.longestWait) {
                switch message {
                case .hello:
                    try? Descriptor.writeAll(client, LinkFrame.encode(.welcome(LinkWelcome(haven: HavenInfo(id: UUID(), name: "Older Haven")))))
                case .watch:
                    try? Descriptor.writeAll(client, LinkFrame.encode(.state(LinkState(projects: [], sessions: []))))
                default:
                    lock.withLock { messages.append(message) }
                }
            }
        }
    }

    private func bytes(_ count: Int) -> Data {
        Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 / 251) })
    }

    // The files in the folders of all sessions.
    private func names(in haven: TestHaven) -> [String] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: haven.paths.files, includingPropertiesForKeys: nil)) ?? []
        return folders.flatMap { (try? FileManager.default.contentsOfDirectory(atPath: $0.path(percentEncoded: false))) ?? [] }.sorted()
    }

    private func startedSession(on connection: HavenConnection, _ haven: TestHaven) async throws -> SessionID {
        let home = try #require(haven.storedState()?.projects.first)
        return try #require(try await connection.startSession(in: home.id, program: .terminal, size: haven.size))
    }

    // `TestHaven.wait` holds its thread. On a machine with few cores, a send that runs at the same
    // time then gets no thread.
    private func eventually(_ condition: () -> Bool) async throws -> Bool {
        let deadline = Date.now.addingTimeInterval(10)
        while !condition() {
            guard Date.now < deadline else {
                return false
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        return true
    }

    private func connected(_ connection: HavenConnection, _ haven: TestHaven) throws {
        let snapshots = Recorder<HavenSnapshot>()
        connection.onChange = { snapshots.add($0) }
        connection.start()
        #expect(try haven.wait { snapshots.last?.isLoaded == true })
    }

    private func piece(_ request: Int, of file: UUID, name: String = "image.png", _ bytes: Data, isLast: Bool) -> LinkMessage {
        .storeFile(StoreFile(request: request, file: file, name: name, bytes: bytes, isLast: isLast))
    }

    @Test func aPairedDeviceSendsAnImageAndAFileAndGetsTheirPaths() async throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let paired = try test.pair(name: "Other Mac", kind: .mac)
        let connection = HavenConnection(route: paired.route, name: "Other Mac", device: .mac, retryDelay: 0.2)
        defer { connection.stop() }
        try connected(connection, test.haven)
        let session = try await startedSession(on: connection, test.haven)
        let image = bytes(900_000)
        let text = bytes(StoreFile.largestPiece)
        let onDisk = try test.haven.folder("other-mac") + "/My notes (2).txt"
        try text.write(to: URL(filePath: onDisk))

        let paths = try await connection.send([
            OutgoingFile(name: "image.png", isImage: true) { image },
            OutgoingFile(at: URL(filePath: onDisk)),
        ], for: session)

        let folder = test.haven.paths.files.appending(path: session.rawValue, directoryHint: .isDirectory).path(percentEncoded: false)
        let files = paths.map { URL(filePath: $0) }
        #expect(paths.count == 2)
        #expect(paths.allSatisfy { $0.hasPrefix(folder) })
        #expect(files.first?.lastPathComponent.wholeMatch(of: /image-[0-9a-f]{8}\.png/) != nil)
        #expect(files.last?.lastPathComponent.wholeMatch(of: /My notes \(2\)-[0-9a-f]{8}\.txt/) != nil)
        #expect(try files.map { try Data(contentsOf: $0) } == [image, text])
        for path in paths {
            #expect(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int == 0o600)
        }
        #expect(try FileManager.default.attributesOfItem(atPath: folder)[.posixPermissions] as? Int == 0o700)
        #expect(names(in: test.haven) == files.map(\.lastPathComponent).sorted())
    }

    @Test func aProgramInASessionOpensTheFileByThePathThatPortalPastes() async throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let paired = try test.pair(name: "Other Mac", kind: .mac)
        let connection = HavenConnection(route: paired.route, name: "Other Mac", device: .mac, retryDelay: 0.2)
        defer { connection.stop() }
        try connected(connection, test.haven)
        let session = try await startedSession(on: connection, test.haven)
        let name = "It's a $HOME `date` (1).txt"

        let paths = try await connection.send([OutgoingFile(name: name, isImage: false) { Data("the text of the file".utf8) }], for: session)
        let result = test.haven.file("result")
        try test.haven.type("cat \(ShellWord.words(for: paths)) > \(result)\r", in: session)

        #expect(try test.haven.wait { test.haven.text(in: result) == "the text of the file" })
    }

    @Test func aHavenTellsEachClientThatItTakesAndGivesFiles() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }

        let paired = try test.pair()

        #expect(paired.client.connection.welcome.takesFiles == true)
        #expect(test.app.connection.welcome.takesFiles == true)
        #expect(paired.client.connection.welcome.givesFiles == true)
        #expect(test.app.connection.welcome.givesFiles == true)
    }

    @Test func anOlderHavenGetsNoMessageForAFileAndKeepsItsConnection() async throws {
        let haven = try OlderHaven()
        defer { haven.cleanUp() }
        let connection = HavenConnection(socket: haven.paths.daemonSocket, client: .portal, name: "test", retryDelay: 600)
        let statuses = Recorder<HavenConnection.Status>()
        let snapshots = Recorder<HavenSnapshot>()
        connection.onStatus = { statuses.add($0) }
        connection.onChange = { snapshots.add($0) }
        defer { connection.stop() }
        connection.start()
        _ = try await eventually { snapshots.last?.isLoaded == true }

        await #expect(throws: FileSendError.havenTakesNoFiles) {
            try await connection.send(OutgoingFile(name: "image.png", isImage: true) { Data("image".utf8) }, for: SessionID.random())
        }

        await #expect(throws: FileOpenError.havenGivesNoFiles) {
            try await connection.open("/etc/hosts", of: SessionID.random(), into: OpenedFiles(folder: haven.paths.files))
        }

        await #expect(throws: FileOpenError.havenGivesNoFiles) {
            try await connection.fullPath(of: "a.txt", in: SessionID.random())
        }

        #expect(snapshots.last?.isLoaded == true)
        #expect(snapshots.last?.takesFiles == false)
        #expect(snapshots.last?.givesFiles == false)
        #expect(haven.requests == [])
        #expect(statuses.all.contains { if case .offline = $0 { true } else { false } } == false)
    }

    @Test func aSendWithoutAConnectionSaysThatPortalIsNotConnected() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let connection = HavenConnection(socket: haven.paths.daemonSocket, client: .portal, name: "test")

        await #expect(throws: HavenRequestError.offline) {
            try await connection.send(OutgoingFile(name: "image.png", isImage: true) { Data("image".utf8) }, for: SessionID.random())
        }
    }

    @Test func nothingGoesWhenOneOfTheFilesIsAFolder() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let connection = HavenConnection(socket: haven.paths.daemonSocket, client: .portal, name: "test", retryDelay: 0.2)
        defer { connection.stop() }
        try connected(connection, haven)

        await #expect(throws: FileSendError.folder) {
            try await connection.send([
                OutgoingFile(name: "image.png", isImage: true) { Data("image".utf8) },
                OutgoingFile(at: URL(filePath: haven.userHome, directoryHint: .isDirectory)),
            ], for: SessionID.random())
        }

        #expect(names(in: haven) == [])
    }

    @Test func aDifferentRequestGetsItsAnswerBetweenTwoPieces() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let client = try haven.client()
        let file = UUID()

        try client.send(piece(1, of: file, Data("one ".utf8), isLast: false))
        let first = try client.done(1)
        try client.send(.folderRequest(FolderRequest(request: 2)))
        let folders = try client.wait { message -> LinkFolders? in
            guard case .folders(let folders) = message else {
                return nil
            }
            return folders
        }
        try client.send(piece(3, of: file, Data("two".utf8), isLast: true))
        let path = try #require(try client.done(3)?.path)

        #expect(first == LinkDone(request: 1))
        #expect(folders?.request == 2)
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "one two")
    }

    @Test func thePartOfAFileGoesAwayWhenTheConnectionOfTheDeviceCloses() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        var paired: DeviceTestHaven.Paired? = try test.pair()
        try paired?.client.send(piece(1, of: UUID(), Data("part".utf8), isLast: false))
        let done = try paired?.client.done(1)
        let duringTheFile = names(in: test.haven)

        paired = nil

        #expect(done == LinkDone(request: 1))
        #expect(duringTheFile.count == 1)
        #expect(try test.haven.wait { names(in: test.haven) == [] })
    }

    @Test func aFileThatIsTooLargeGivesTheReasonAndTheConnectionStays() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let client = try haven.client()
        let file = UUID()
        let full = Data(count: StoreFile.largestPiece)
        let last = StoreFile.largestFile / StoreFile.largestPiece + 1

        for request in 1..<last {
            try client.send(piece(request, of: file, full, isLast: false))
            _ = try #require(try client.done(request))
        }
        try client.send(piece(last, of: file, full, isLast: true))
        let failure = try client.failure(last)
        try client.send(piece(last + 1, of: UUID(), Data("small".utf8), isLast: true))

        #expect(failure?.reason == "This file is too large to send. The limit is 50 MB.")
        #expect(try client.done(last + 1)?.path != nil)
        #expect(names(in: haven).count == 1)
    }

    @Test func aSendThatIsCanceledLeavesNothing() async throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let paired = try test.pair(name: "Other Mac", kind: .mac)
        let connection = HavenConnection(route: paired.route, name: "Other Mac", device: .mac, retryDelay: 0.2)
        defer { connection.stop() }
        try connected(connection, test.haven)
        let session = try await startedSession(on: connection, test.haven)
        let large = Data(count: StoreFile.largestFile)

        for _ in 0...ReceivedFiles.mostAtTheSameTime {
            let sending = Task { try await connection.send(OutgoingFile(name: "large.bin", isImage: false) { large }, for: session) }
            #expect(try await eventually { names(in: test.haven).contains(where: ReceivedFileName.isOfAPart) })
            sending.cancel()

            await #expect(throws: CancellationError.self) { try await sending.value }
            #expect(names(in: test.haven) == [])
        }
    }

    // A client can do this only after its `hello`, as each request of Portal.
    @Test func aFileBeforeTheHelloClosesTheConnection() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let descriptor = try UnixSocket.connect(to: haven.paths.daemonSocket)
        defer { Descriptor.close(descriptor) }
        var decoder = LinkDecoder()

        try Descriptor.writeAll(descriptor, LinkFrame.encode(piece(1, of: UUID(), Data("text".utf8), isLast: true)))

        #expect(throws: ConnectionError.closed) {
            try SocketReading.nextMessage(from: descriptor, &decoder, timeout: 5000)
        }
        #expect(names(in: haven) == [])
    }

    // The rest of the file must not start a new file on the next connection.
    @Test func aConnectionThatIsLostDuringAFileGivesNoFile() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        let connection = HavenConnection(socket: haven.paths.daemonSocket, client: .portal, name: "test", retryDelay: 0.02)
        let snapshots = Recorder<HavenSnapshot>()
        connection.onChange = { snapshots.add($0) }
        defer { connection.stop() }
        connection.start()
        _ = try haven.wait { snapshots.last?.isLoaded == true }
        let session = try await startedSession(on: connection, haven)
        let large = Data(count: StoreFile.largestFile)
        let sending = Task { try await connection.send(OutgoingFile(name: "large.bin", isImage: false) { large }, for: session) }
        #expect(try await eventually { names(in: haven).contains(where: ReceivedFileName.isOfAPart) })

        kill(daemon.processIdentifier, SIGKILL)
        let restarted = try haven.startDaemon()
        defer { haven.stop(restarted) }

        await #expect(throws: HavenRequestError.offline) { try await sending.value }
        #expect(try haven.wait { snapshots.last?.loadCount == 2 })
        #expect(names(in: haven) == [])
    }

    @Test func aRestartOfHavenRemovesThePartOfAFile() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        let client = try haven.client()
        try client.send(piece(1, of: UUID(), Data("part".utf8), isLast: false))
        _ = try client.done(1)
        kill(daemon.processIdentifier, SIGKILL)
        _ = try haven.wait { !daemon.isRunning }
        let afterTheKill = names(in: haven)

        let restarted = try haven.startDaemon()
        defer { haven.stop(restarted) }

        #expect(afterTheKill.count == 1)
        #expect(try haven.wait { names(in: haven) == [] })
    }
}
