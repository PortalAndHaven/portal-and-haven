import Foundation
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenNoise
@testable import HavenWire

// A program of the user can write in the state file of Haven. A device that it adds there never got the
// click on "Confirm".
struct DeviceOfAnotherProgramTests {
    private func write(_ state: HavenState, to haven: TestHaven) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(state).write(to: haven.paths.support.appending(path: "state.json"))
    }

    private func connects(_ route: DeviceRoute, key: NoisePrivateKey, to haven: TestHaven, port: UInt16) -> Bool {
        var changed = route
        changed.key = key
        changed.port = port
        return (try? TestClient(route: changed, name: "iPhone")) != nil
    }

    // The port of a daemon of a test is a different one after each start.
    private func port(of app: TestClient) throws -> UInt16 {
        let request = app.nextRequest()
        try app.send(.startPairing(StartPairing(request: request)))
        return try #require(try app.wait { message -> UInt16? in
            guard case .pairing(let pairing) = message, pairing.request == request else {
                return nil
            }
            return pairing.invitation.port
        })
    }

    @Test func aDeviceThatAnotherProgramAddedCannotConnect() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let paired = try test.pair()
        test.haven.stop(test.daemon)
        let key = NoisePrivateKey()
        var state = try #require(test.haven.storedState())
        state.devices.append(StoredDevice(id: UUID(), name: "Not mine", kind: .iPhone, publicKey: key.publicKey, pairedAt: .now, lastSeen: nil))
        try write(state, to: test.haven)

        let daemon = try test.haven.startDaemon(forDevices: true)
        defer { test.haven.stop(daemon) }
        let app = try test.haven.client("Haven app", app: .havenApp)
        try app.send(.watch)
        let shown = try #require(try app.state())
        let portal = try test.haven.client("Portal")
        try portal.send(.watch)
        let shownInPortal = try #require(try portal.state())
        let port = try port(of: app)

        #expect(shown.devices.map(\.id) == [paired.id])
        #expect(shown.blockedDevices?.map(\.name) == ["Not mine"])
        #expect(shownInPortal.blockedDevices == nil)
        #expect(test.haven.storedState()?.devices.map(\.id) == [paired.id])
        #expect(!connects(paired.route, key: key, to: test.haven, port: port))
        #expect(connects(paired.route, key: paired.route.key, to: test.haven, port: port))
    }

    @Test func aHavenWithANewKeyBlamesNoProgramForTheDevicesOfBefore() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        _ = try test.pair()
        test.haven.stop(test.daemon)
        try FileManager.default.removeItem(at: test.haven.paths.support.appending(path: "connection-keys-2"))

        let daemon = try test.haven.startDaemon(forDevices: true)
        defer { test.haven.stop(daemon) }
        let app = try test.haven.client("Haven app", app: .havenApp)
        try app.send(.watch)
        let shown = try #require(try app.state())

        #expect(shown.devices.isEmpty)
        #expect(shown.blockedDevices == nil)
    }

    @Test func aRemovedDeviceDoesNotComeBackWithAnOlderFile() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let paired = try test.pair()
        let older = try #require(test.haven.storedState())
        let request = test.app.nextRequest()
        try test.app.send(.removeDevice(RemoveDevice(request: request, device: paired.id)))
        _ = try #require(try test.app.done(request))
        test.haven.stop(test.daemon)
        try write(older, to: test.haven)

        let daemon = try test.haven.startDaemon(forDevices: true)
        defer { test.haven.stop(daemon) }
        let app = try test.haven.client("Haven app", app: .havenApp)
        let port = try port(of: app)

        #expect(test.haven.storedState()?.devices == [])
        #expect(!connects(paired.route, key: paired.route.key, to: test.haven, port: port))
    }
}
