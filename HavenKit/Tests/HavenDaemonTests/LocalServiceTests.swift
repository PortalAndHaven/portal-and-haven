import Darwin
import Foundation
import HavenClient
import HavenCore
import HavenTestSupport
import HavenWire
import Synchronization
import Testing
@preconcurrency import XPC
@testable import HavenDaemon

// The listener of these tests has no name in macOS. So the two sides are in this process, and the test
// says which program asks.
struct LocalServiceTests {
    private final class Service: Sendable {
        let paths: HavenPaths
        let program = Mutex<LocalProgram?>(.tool)
        private let listener = Mutex<xpc_connection_t?>(nil)
        private let running = Mutex<LocalServiceServer?>(nil)
        private let olderSessions: LocalServiceServer.ReadSessions

        init(olderSessions: @escaping LocalServiceServer.ReadSessions = { [] }) throws {
            self.olderSessions = olderSessions
            paths = HavenPaths(home: URL(filePath: "/tmp/hv-\(SessionID.random().rawValue)", directoryHint: .isDirectory))
            try paths.prepare()
            try start()
        }

        deinit {
            stop()
            try? FileManager.default.removeItem(at: paths.home)
        }

        var server: LocalServiceServer { running.withLock { $0! } }

        func start() throws {
            let new = xpc_connection_create(nil, nil)
            let server = try LocalServiceServer(
                listener: new,
                paths: paths,
                olderSessions: olderSessions,
                programOf: { [weak self] message in self?.programOf(message) },
                log: { _ in }
            )
            server.start()
            listener.withLock { $0 = new }
            running.withLock { $0 = server }
        }

        func stop() {
            running.withLock { server in
                server?.stop()
                server = nil
            }
        }

        func client() -> LocalServiceClient {
            LocalServiceClient(shortestWait: 0.05) { [weak self] queue in
                guard let listener = self?.listener.withLock({ $0 }) else {
                    return xpc_connection_create(nil, queue)
                }
                let connection = xpc_connection_create_from_endpoint(xpc_endpoint_create(listener))
                xpc_connection_set_target_queue(connection, queue)
                return connection
            }
        }

        // The program of the first message of a client counts for each message of that client.
        func client(as program: LocalProgram?) -> LocalServiceClient {
            self.program.withLock { $0 = program }
            return client()
        }

        private let known = Mutex<[(connection: xpc_connection_t, program: LocalProgram?)]>([])

        private func programOf(_ message: xpc_object_t) -> LocalProgram? {
            guard let sender = xpc_dictionary_get_remote_connection(message) else {
                return nil
            }
            let next = program.withLock { $0 }
            return known.withLock { known in
                if let entry = known.first(where: { $0.connection === sender }) {
                    return entry.program
                }
                known.append((sender, next))
                return next
            }
        }
    }

    private func waitUntil(_ condition: () -> Bool) -> Bool {
        let end = Date(timeIntervalSinceNow: 5)
        while !condition() {
            guard Date.now < end else {
                return false
            }
            usleep(10_000)
        }
        return true
    }

    private func passesBytes(from one: Int32, to other: Int32) throws -> Bool {
        try Descriptor.writeAll(one, Array("hello".utf8))
        var buffer = [UInt8](repeating: 0, count: 16)
        guard Descriptor.waitUntilReadable(other, milliseconds: 2000) else {
            return false
        }
        return Descriptor.read(other, into: &buffer) == .bytes(5)
    }

    @Test func aClientGetsAConnectionToTheDaemon() throws {
        let service = try Service()

        let own = try service.client(as: .portal).open(.daemon)
        defer { Descriptor.close(own) }

        let new = try #require(service.server.clients.take().first)
        defer { Descriptor.close(new.descriptor) }
        #expect(new.program == .portal)
        #expect(try passesBytes(from: own, to: new.descriptor))
        #expect(fcntl(own, F_GETFD) & FD_CLOEXEC != 0)
    }

    @Test func aKeeperGetsEachConnectionToItsSession() throws {
        let service = try Service()
        let id = SessionID.random()
        let connections = try Inbox<Int32>()
        let keeper = service.client(as: .keeper)

        #expect(keeper.offer(.session(id)) { connections.put($0) })
        let own = try service.client(as: .tool).open(.session(id))
        defer { Descriptor.close(own) }

        #expect(Descriptor.waitUntilReadable(connections.descriptor, milliseconds: 2000))
        let atTheKeeper = try #require(connections.take().first)
        defer { Descriptor.close(atTheKeeper) }
        #expect(try passesBytes(from: own, to: atTheKeeper))
    }

    @Test func aSessionThatDoesNotRunGivesTheErrorOfASocketThatIsNotThere() throws {
        let service = try Service()

        #expect(throws: SystemError("connect", code: ENOENT)) {
            try service.client(as: .tool).open(.session(.random()))
        }
    }

    @Test func aProgramThatIsNotOfHavenGetsNoConnection() throws {
        let service = try Service()

        #expect(throws: SystemError("connect", code: ENOENT)) {
            try service.client(as: nil).open(.daemon)
        }
        #expect(service.server.clients.take().isEmpty)
    }

    @Test(arguments: [
        (LocalProgram.keeper, LocalDoor.daemon),
        (.portal, .portal),
        (.havenApp, .portal),
        (.keeper, .portal),
    ])
    func aProgramOpensOnlyTheDoorsThatItNeeds(program: LocalProgram, door: LocalDoor) throws {
        let service = try Service()
        let portal = service.client(as: .portal)
        #expect(portal.offer(.portal) { Descriptor.close($0) })

        #expect(throws: SystemError.self) {
            try service.client(as: program).open(door)
        }
    }

    @Test(arguments: [LocalProgram.portal, .havenApp, .keeper])
    func onlyTheToolOpensASessionWithoutTheDaemon(program: LocalProgram) throws {
        let service = try Service()
        let id = SessionID.random()
        let keeper = service.client(as: .keeper)
        #expect(keeper.offer(.session(id)) { Descriptor.close($0) })

        #expect(throws: SystemError.self) {
            try service.client(as: program).open(.session(id))
        }
    }

    @Test func aProgramOffersOnlyItsOwnDoor() throws {
        let service = try Service()
        let id = SessionID.random()

        let tool = service.client(as: .tool)
        #expect(!tool.offer(.session(id)) { Descriptor.close($0) })
        tool.withdraw(.session(id))
        let keeper = service.client(as: .keeper)
        #expect(!keeper.offer(.daemon) { Descriptor.close($0) })
        keeper.withdraw(.daemon)

        #expect(service.server.offeredSessions.isEmpty)
        #expect(throws: SystemError("connect", code: ENOENT)) {
            try service.server.openKeeper(of: id)
        }
    }

    @Test func theFirstKeeperOfASessionKeepsIt() throws {
        let service = try Service()
        let id = SessionID.random()
        let first = service.client(as: .keeper)
        let second = service.client(as: .keeper)

        #expect(first.offer(.session(id)) { Descriptor.close($0) })
        #expect(!second.offer(.session(id)) { Descriptor.close($0) })
        second.withdraw(.session(id))
    }

    @Test func aKeeperOffersItsSessionAgainAfterANewStartOfHavend() throws {
        let service = try Service()
        let id = SessionID.random()
        let keeper = service.client(as: .keeper)
        #expect(keeper.offer(.session(id)) { Descriptor.close($0) })

        service.stop()
        try service.start()

        #expect(waitUntil {
            guard let connection = try? service.server.openKeeper(of: id) else {
                return false
            }
            Descriptor.close(connection)
            return true
        })
    }

    @Test func aSessionThatIsNotReadyAppearsAtTheNextLook() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let id = try haven.launchKeeper(in: try haven.folder("outside"))
        var isReady = false
        let keepers = KeeperDoors(
            open: { id in
                guard isReady else {
                    throw SystemError("connect", code: EAGAIN)
                }
                return try UnixSocket.connect(to: haven.paths.socket(for: id))
            },
            offered: { [] }
        )
        let engine = try HavenEngine(store: try haven.store(), paths: haven.paths, environment: haven.environment, terminfoFolder: nil, keepers: keepers)
        #expect(engine.session(id) == nil)

        isReady = true
        try engine.refresh()

        #expect(engine.session(id)?.live?.id == id)
    }

    @Test func aSessionWithoutItsFileStaysWhileItsKeeperOffersIt() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let id = try haven.launchKeeper(in: try haven.folder("outside"))
        let hidden = haven.paths.home.appending(path: "hidden.sock")
        try FileManager.default.moveItem(at: haven.paths.socket(for: id), to: hidden)
        defer { try? FileManager.default.moveItem(at: hidden, to: haven.paths.socket(for: id)) }
        let keepers = KeeperDoors(open: { _ in try UnixSocket.connect(to: hidden) }, offered: { [id] })

        let engine = try HavenEngine(store: try haven.store(), paths: haven.paths, environment: haven.environment, terminfoFolder: nil, keepers: keepers)

        #expect(engine.session(id)?.live?.id == id)
    }

    @Test func havendOpensTheHavenAppAFewTimesForEachVersion() {
        let file = URL(filePath: "/tmp/hv-opened-\(UUID().uuidString)")
        defer { unlink(file.path(percentEncoded: false)) }

        let first = (0..<5).map { _ in HavenAppStart.takesATry(version: "1", file: file) }
        let second = HavenAppStart.takesATry(version: "2", file: file)

        #expect(first == [true, true, true, false, false])
        #expect(second)
    }

    @Test func havendDoesNotOpenTheHavenAppWhenItCannotCountTheTry() {
        let file = URL(filePath: "/tmp/hv-no-folder-\(UUID().uuidString)/opened")

        #expect(!HavenAppStart.takesATry(version: "1", file: file))
    }

    @Test func onlyTheHavendOfTheLaunchdJobUsesTheService() {
        #expect(HavenAppStart.isOfTheLaunchdJob(["XPC_SERVICE_NAME": HavenIdentifiers.daemon]))
        #expect(!HavenAppStart.isOfTheLaunchdJob(["XPC_SERVICE_NAME": "0"]))
        #expect(!HavenAppStart.isOfTheLaunchdJob([:]))
    }

    // After a slow start of havend, a keeper can offer its session two times.
    @Test func eachConnectionArrivesAfterASecondOfferOfTheSameKeeper() throws {
        let service = try Service()
        let id = SessionID.random()
        let connections = try Inbox<Int32>()
        let keeper = service.client(as: .keeper)
        #expect(keeper.offer(.session(id)) { connections.put($0) })
        #expect(keeper.offer(.session(id)) { connections.put($0) })
        let count = 12

        let opened = try (0..<count).map { _ in try service.server.openKeeper(of: id) }

        var arrived: [Int32] = []
        #expect(waitUntil {
            arrived += connections.take()
            return arrived.count == count
        })
        (arrived + opened).forEach(Descriptor.close)
    }

    @Test func anEndedOlderSessionDoesNotCountAgain() throws {
        let id = SessionID.random()
        let service = try Service(olderSessions: { [id] })
        #expect(service.server.readTheOlderSessions())
        service.server.keepOlderSessions(of: [])
        let listener = try UnixSocket.listen(at: service.paths.socket(for: id))
        defer { Descriptor.close(listener) }

        #expect(throws: SystemError("connect", code: EAGAIN)) {
            try service.server.openKeeper(of: id)
        }
    }

    @Test func havendFindsItsApp() {
        let inTheApp = URL(filePath: "/Applications/Haven.app/Contents/Helpers/havend")
        let outside = URL(filePath: "/tmp/build/debug/havend")

        #expect(HavenAppStart.app(ofHavend: inTheApp)?.path(percentEncoded: false).hasPrefix("/Applications/Haven.app") == true)
        #expect(HavenAppStart.app(ofHavend: outside) == nil)
    }

    @Test func manyConnectionsAtTheSameMomentAllArrive() throws {
        let service = try Service()
        let id = SessionID.random()
        let connections = try Inbox<Int32>()
        let keeper = service.client(as: .keeper)
        #expect(keeper.offer(.session(id)) { connections.put($0) })
        let count = 40

        let opened = Mutex<[Int32]>([])
        DispatchQueue.concurrentPerform(iterations: count) { _ in
            if let connection = try? service.server.openKeeper(of: id) {
                opened.withLock { $0.append(connection) }
            }
        }

        var arrived: [Int32] = []
        #expect(waitUntil {
            arrived += connections.take()
            return arrived.count == count
        })
        #expect(opened.withLock { $0.count } == count)
        (arrived + opened.withLock { $0 }).forEach(Descriptor.close)
    }

    @Test func theFirstPortalGetsTheDoorBackWhenTheSecondOneEnds() throws {
        let service = try Service()
        let atTheFirst = try Inbox<Int32>()
        let first = service.client(as: .portal)
        #expect(first.offer(.portal) { atTheFirst.put($0) })
        let second = service.client(as: .portal)
        #expect(second.offer(.portal) { Descriptor.close($0) })
        let tool = service.client(as: .tool)

        Descriptor.close(try tool.open(.portal))
        #expect(atTheFirst.take().isEmpty)
        second.withdraw(.portal)
        #expect(waitUntil {
            guard let connection = try? tool.open(.portal) else {
                return false
            }
            Descriptor.close(connection)
            let arrived = atTheFirst.take()
            arrived.forEach(Descriptor.close)
            return !arrived.isEmpty
        })
    }

    @Test func aProgramThatLeavesADoorGetsNoConnectionAnymore() throws {
        let service = try Service()
        let id = SessionID.random()
        let keeper = service.client(as: .keeper)
        #expect(keeper.offer(.session(id)) { Descriptor.close($0) })
        #expect(service.server.offeredSessions == [id])

        keeper.withdraw(.session(id))

        #expect(waitUntil { service.server.offeredSessions.isEmpty })
        #expect(throws: SystemError("connect", code: ENOENT)) {
            try service.server.openKeeper(of: id)
        }
    }

    @Test func havendRestoresTheFileOfASession() throws {
        let service = try Service()
        let id = SessionID.random()
        let file = service.paths.socket(for: id)
        let keeper = service.client(as: .keeper)
        #expect(keeper.offer(.session(id)) { Descriptor.close($0) })

        service.server.restoreTheFiles()
        #expect(KeeperMark(at: file) == .process(getpid()))

        unlink(file.path(percentEncoded: false))
        let listener = try UnixSocket.listen(at: file)
        defer { Descriptor.close(listener) }
        service.server.restoreTheFiles()
        #expect(KeeperMark(at: file) == .process(getpid()))
    }

    @Test func aSocketOfAnotherProgramGetsNoConnection() throws {
        let service = try Service()
        let id = SessionID.random()
        let listener = try UnixSocket.listen(at: service.paths.socket(for: id))
        defer { Descriptor.close(listener) }

        #expect(throws: SystemError("connect", code: EAGAIN)) {
            try service.server.openKeeper(of: id)
        }
        #expect(throws: SystemError("connect", code: ENOENT)) {
            try service.client(as: .tool).open(.session(id))
        }
        #expect(KeeperMark(at: service.paths.socket(for: id)) == .socket)
    }

    @Test func aSessionOfAnOlderHavenLosesItsSocketWhenItsKeeperOffersIt() throws {
        let id = SessionID.random()
        let service = try Service(olderSessions: { [id] })
        service.server.readTheOlderSessions()
        let keeper = service.client(as: .keeper)
        #expect(keeper.offer(.session(id)) { Descriptor.close($0) })
        keeper.withdraw(.session(id))
        #expect(waitUntil { service.server.offeredSessions.isEmpty })
        let listener = try UnixSocket.listen(at: service.paths.socket(for: id))
        defer { Descriptor.close(listener) }

        #expect(throws: SystemError("connect", code: EAGAIN)) {
            try service.server.openKeeper(of: id)
        }
    }

    @Test func aListOfOlderSessionsThatDidNotReadIsReadAgain() throws {
        let id = SessionID.random()
        let isClosed = Mutex(true)
        let service = try Service(olderSessions: {
            guard !isClosed.withLock({ $0 }) else {
                throw HavenKeyError.keyNotValid
            }
            return [id]
        })
        let listener = try UnixSocket.listen(at: service.paths.socket(for: id))
        defer { Descriptor.close(listener) }

        #expect(throws: SystemError("connect", code: EAGAIN)) {
            try service.server.openKeeper(of: id)
        }
        isClosed.withLock { $0 = false }

        Descriptor.close(try service.server.openKeeper(of: id))
    }

    @Test func aSessionOfAnOlderHavenOpensThroughItsSocket() throws {
        let id = SessionID.random()
        let service = try Service(olderSessions: { [id] })
        let listener = try UnixSocket.listen(at: service.paths.socket(for: id))
        defer { Descriptor.close(listener) }

        let own = try service.server.openKeeper(of: id)
        defer { Descriptor.close(own) }

        #expect(Descriptor.waitUntilReadable(listener, milliseconds: 2000))
        let atTheKeeper = try #require(try UnixSocket.accept(listener))
        defer { Descriptor.close(atTheKeeper) }
        #expect(try passesBytes(from: own, to: atTheKeeper))
    }

    @Test func aSessionWhoseKeeperIsGoneGivesTheErrorOfADeadSocket() throws {
        let service = try Service()
        let id = SessionID.random()
        try KeeperMark.write(to: service.paths.socket(for: id))

        #expect(throws: SystemError("connect", code: ECONNREFUSED)) {
            try service.server.openKeeper(of: id)
        }
    }

    @Test func theWaitForTheKeepersEndsWithoutAKeeperThatIsGone() throws {
        let service = try Service()
        try KeeperMark.write(to: service.paths.socket(for: .random()))
        let clock = ContinuousClock()

        let time = clock.measure { service.server.waitForTheKeepers(atMost: 5) }

        #expect(time < .seconds(1))
    }

    @Test(arguments: [
        (LocalProgram.havenApp, ClientApp.havenApp),
        (.portal, .portal),
        (.tool, .tool),
    ])
    func aProgramCanOnlySayThatItIsItself(program: LocalProgram, app: ClientApp) throws {
        let (one, other) = try UnixSocket.pair()
        defer { Descriptor.close(other) }
        let client = LinkClient(descriptor: one, program: program)

        let accepted = [ClientApp.havenApp, .portal, .tool].filter(client.canSayThatItIs)

        #expect(accepted == [app])
    }
}
