import Foundation
import HavenTestSupport
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenWire

// The Haven app and Portal on the Mac with Haven, each with its own connection to one daemon.
private final class LocalPortalTestHaven {
    static let refusal = "Portal on this Mac was removed from Haven's devices. To allow it again, open Haven's settings, click Devices, then click Allow."

    let haven: TestHaven
    private(set) var daemon: Process
    private(set) var app: TestClient
    let firstState: LinkState

    // A step that fails after the start of the daemon must not leave the daemon and its folder.
    init() throws {
        haven = try TestHaven()
        daemon = try haven.startDaemon()
        do {
            app = try haven.client("Haven app", app: .havenApp)
            try app.send(.watch)
            firstState = try #require(try app.state())
        } catch {
            haven.stop(daemon)
            haven.cleanUp()
            throw error
        }
    }

    func cleanUp() {
        haven.stop(daemon)
        haven.cleanUp()
    }

    func portal() throws -> TestClient {
        try haven.client("Portal on this Mac")
    }

    func restartTheDaemon() throws -> LinkState {
        haven.stop(daemon)
        daemon = try haven.startDaemon()
        app = try haven.client("Haven app", app: .havenApp)
        try app.send(.watch)
        return try #require(try app.state())
    }

    func change(seconds: Double = 10, from start: Int = 0, where match: @escaping (LocalPortal) -> Bool) throws -> LocalPortal? {
        try app.wait(seconds: seconds, from: start) { message -> LocalPortal? in
            guard case .localPortalChanged(let portal) = message, match(portal) else {
                return nil
            }
            return portal
        }
    }

    func block(_ isBlocked: Bool, as client: TestClient? = nil) throws -> LinkDone? {
        let client = client ?? app
        let request = client.nextRequest()
        try client.send(.changeLocalPortal(ChangeLocalPortal(request: request, isBlocked: isBlocked)))
        return try client.done(request)
    }
}

struct LocalPortalTests {
    @Test func theHavenAppSeesWhenPortalOnTheMacConnectsAndLeaves() throws {
        let test = try LocalPortalTestHaven()
        defer { test.cleanUp() }

        var portal: TestClient? = try test.portal()
        let connected = try withExtendedLifetime(portal) {
            try test.change { $0.isConnected }
        }
        let afterTheConnect = test.app.received.count
        portal = nil
        let left = try test.change(from: afterTheConnect) { !$0.isConnected }

        #expect(test.firstState.localPortal == LocalPortal())
        #expect(connected == LocalPortal(isConnected: true))
        #expect(left == LocalPortal())
    }

    @Test func aSecondHavenAppGetsPortalOnTheMacInItsState() throws {
        let test = try LocalPortalTestHaven()
        defer { test.cleanUp() }
        let portal = try test.portal()
        _ = try #require(try test.change { $0.isConnected })

        let second = try test.haven.client("Haven app", app: .havenApp)
        try second.send(.watch)
        let state = try #require(try second.state())

        #expect(state.localPortal == LocalPortal(isConnected: true))
        #expect(portal.haven == test.haven.storedState()?.haven)
    }

    @Test func theHavenToolIsNotPortalOnTheMac() throws {
        let test = try LocalPortalTestHaven()
        defer { test.cleanUp() }

        let tool = try test.haven.client("haven list", app: .tool)
        try tool.send(.watch)
        let toolState = try #require(try tool.state())
        let change = try test.change(seconds: 0.5) { _ in true }

        #expect(change == nil)
        #expect(toolState.localPortal == nil)
    }

    @Test func portalOnTheMacDoesNotGetItsOwnLine() throws {
        let test = try LocalPortalTestHaven()
        defer { test.cleanUp() }
        let portal = try test.portal()
        try portal.send(.watch)

        let state = try #require(try portal.state())

        #expect(state.localPortal == nil)
    }

    @Test func portalOnTheMacThatTheUserRemovesLosesEachConnectionAndIsRefused() throws {
        let test = try LocalPortalTestHaven()
        defer { test.cleanUp() }
        let portal = try test.portal()
        try portal.send(.watch)
        let home = try #require(try portal.state()?.projects.first)
        let session = try #require(try portal.startSession(in: home.id, size: test.haven.size))
        let window = try KeeperConnection.open(session: session, throughDaemon: test.haven.paths.daemonSocket, hello: Hello(kind: .terminal, size: test.haven.size))

        let done = try test.block(true)
        let blocked = try test.change { $0.isBlocked }

        #expect(done != nil)
        #expect(blocked == LocalPortal(isConnected: false, isBlocked: true))
        #expect(throws: ConnectionError.closed) {
            while true {
                _ = try portal.connection.nextMessage(timeout: 5000)
            }
        }
        #expect(throws: ConnectionError.closed) {
            while true {
                _ = try window.nextMessage(timeout: 5000)
            }
        }
        #expect(throws: ConnectionError.refused(LocalPortalTestHaven.refusal)) {
            _ = try test.portal()
        }
        #expect(test.haven.storedState()?.blocksLocalPortal == true)
        #expect(test.haven.hasSocket(session))
    }

    @Test func portalOnTheMacCannotOpenASessionWhileItIsBlocked() throws {
        let test = try LocalPortalTestHaven()
        defer { test.cleanUp() }
        let portal = try test.portal()
        try portal.send(.watch)
        let home = try #require(try portal.state()?.projects.first)
        let session = try #require(try portal.startSession(in: home.id, size: test.haven.size))
        _ = try #require(try test.block(true))

        #expect(throws: ConnectionError.refused(LocalPortalTestHaven.refusal)) {
            try KeeperConnection.open(session: session, throughDaemon: test.haven.paths.daemonSocket, hello: Hello(kind: .terminal, size: test.haven.size))
        }
        _ = try #require(try test.block(false))
        let window = try KeeperConnection.open(session: session, throughDaemon: test.haven.paths.daemonSocket, hello: Hello(kind: .terminal, size: test.haven.size))

        #expect(window.session.id == session)
    }

    @Test func aSessionWindowOfPortalClosesAlsoWhenPortalHasNoControlConnectionAtThatMoment() throws {
        let test = try LocalPortalTestHaven()
        defer { test.cleanUp() }
        var portal: TestClient? = try test.portal()
        try portal?.send(.watch)
        let home = try #require(try portal?.state()?.projects.first)
        let session = try #require(try portal?.startSession(in: home.id, size: test.haven.size))
        let window = try KeeperConnection.open(session: session, throughDaemon: test.haven.paths.daemonSocket, hello: Hello(kind: .terminal, size: test.haven.size))
        _ = try #require(try test.change { $0.isConnected })
        let afterTheConnect = test.app.received.count
        portal = nil
        _ = try #require(try test.change(from: afterTheConnect) { !$0.isConnected })

        _ = try #require(try test.block(true))

        #expect(throws: ConnectionError.closed) {
            while true {
                _ = try window.nextMessage(timeout: 5000)
            }
        }
    }

    @Test func aSessionThatPortalOpenedBeforeItsRefusedHelloClosesAfterARestartOfHaven() throws {
        let test = try LocalPortalTestHaven()
        defer { test.cleanUp() }
        var portal: TestClient? = try test.portal()
        try portal?.send(.watch)
        let home = try #require(try portal?.state()?.projects.first)
        let session = try #require(try portal?.startSession(in: home.id, size: test.haven.size))
        portal = nil
        _ = try #require(try test.block(true))
        _ = try test.restartTheDaemon()
        let window = try KeeperConnection.open(session: session, throughDaemon: test.haven.paths.daemonSocket, hello: Hello(kind: .terminal, size: test.haven.size))

        #expect(throws: ConnectionError.refused(LocalPortalTestHaven.refusal)) {
            _ = try test.portal()
        }

        #expect(throws: ConnectionError.closed) {
            while true {
                _ = try window.nextMessage(timeout: 5000)
            }
        }
    }

    @Test func theHavenAppAndTheHavenToolStillConnectWhilePortalOnTheMacIsBlocked() throws {
        let test = try LocalPortalTestHaven()
        defer { test.cleanUp() }
        _ = try #require(try test.block(true))

        let tool = try test.haven.client("haven list", app: .tool)
        let secondApp = try test.haven.client("Haven app", app: .havenApp)
        try secondApp.send(.watch)
        let state = try #require(try secondApp.state())

        #expect(tool.haven == test.haven.storedState()?.haven)
        #expect(state.localPortal == LocalPortal(isConnected: false, isBlocked: true))
    }

    @Test func portalOnTheMacConnectsAgainAfterTheUserAllowsIt() throws {
        let test = try LocalPortalTestHaven()
        defer { test.cleanUp() }
        _ = try #require(try test.block(true))
        _ = try #require(try test.change { $0.isBlocked })
        let afterTheBlock = test.app.received.count

        let done = try test.block(false)
        let allowed = try test.change(from: afterTheBlock) { !$0.isBlocked }
        let portal = try test.portal()
        let connected = try test.change(from: afterTheBlock) { $0.isConnected }

        #expect(done != nil)
        #expect(allowed == LocalPortal())
        #expect(portal.haven == test.haven.storedState()?.haven)
        #expect(connected == LocalPortal(isConnected: true))
        #expect(test.haven.storedState()?.blocksLocalPortal == false)
    }

    @Test func portalOnTheMacIsStillBlockedAfterARestartOfHaven() throws {
        let test = try LocalPortalTestHaven()
        defer { test.cleanUp() }
        _ = try #require(try test.block(true))

        let state = try test.restartTheDaemon()

        #expect(state.localPortal == LocalPortal(isConnected: false, isBlocked: true))
        #expect(throws: ConnectionError.refused(LocalPortalTestHaven.refusal)) {
            _ = try test.portal()
        }
    }

    @Test func aDeviceCannotChangePortalOnTheMac() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let paired = try test.pair()

        let request = paired.client.nextRequest()
        try paired.client.send(.changeLocalPortal(ChangeLocalPortal(request: request, isBlocked: true)))
        let refusal = try paired.client.failure(request)

        #expect(refusal?.reason == "Portal on the Mac can only be changed at the Mac with Haven.")
        #expect(test.haven.storedState()?.blocksLocalPortal == false)
    }

    @Test func aDeviceDoesNotGetPortalOnTheMac() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let paired = try test.pair()
        try paired.client.send(.watch)

        let state = try #require(try paired.client.state())

        #expect(state.localPortal == nil)
    }
}
