import Foundation
import Testing
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenNoise

struct DeviceStateTests {
    private let time = Date(timeIntervalSince1970: 1_800_000_000)

    private func state() -> HavenState {
        HavenState(havenName: "Test Mac", homeFolder: "/Users/someone")
    }

    @Test func aNewHavenHasNoDevicesAndListensOnNoNetwork() {
        let state = state()

        #expect(state.devices.isEmpty)
        #expect(!state.settings.listensOnHomeNetwork)
        #expect(!state.settings.listensOnVPN)
    }

    @Test func aNewDeviceIsInTheListWithItsKey() {
        var state = state()
        let key = NoisePrivateKey().publicKey

        let device = state.addDevice(name: "  iPhone of Tim \n", kind: .iPhone, publicKey: key, at: time)

        #expect(state.devices == [device])
        #expect(device.name == "iPhone of Tim")
        #expect(device.kind == .iPhone)
        #expect(device.pairedAt == time)
        #expect(device.lastSeen == nil)
        #expect(state.device(withKey: key) == device)
        #expect(state.device(withKey: NoisePrivateKey().publicKey) == nil)
    }

    @Test func aDeviceWithoutANameGetsTheNameOfItsKind() {
        var state = state()

        let phone = state.addDevice(name: "  ", kind: .iPhone, publicKey: NoisePrivateKey().publicKey, at: time)
        let tablet = state.addDevice(name: "", kind: .iPad, publicKey: NoisePrivateKey().publicKey, at: time)
        let mac = state.addDevice(name: "", kind: .mac, publicKey: NoisePrivateKey().publicKey, at: time)

        #expect([phone.name, tablet.name, mac.name] == ["iPhone", "iPad", "Mac"])
    }

    @Test func aNameOfADeviceThatIsTooLongIsCut() {
        var state = state()

        let device = state.addDevice(name: String(repeating: "a", count: Device.longestName + 5), kind: .mac, publicKey: NoisePrivateKey().publicKey, at: time)

        #expect(device.name.count == Device.longestName)
    }

    @Test func aDeviceThatPairsAgainWithTheSameKeyReplacesItsOldLine() {
        var state = state()
        let key = NoisePrivateKey().publicKey
        let first = state.addDevice(name: "iPhone", kind: .iPhone, publicKey: key, at: time)

        let second = state.addDevice(name: "New name", kind: .iPhone, publicKey: key, at: time)

        #expect(state.devices == [second])
        #expect(first.id != second.id)
    }

    @Test func aRemovedDeviceIsGone() throws {
        var state = state()
        let device = state.addDevice(name: "iPad", kind: .iPad, publicKey: NoisePrivateKey().publicKey, at: time)
        let other = state.addDevice(name: "iPhone", kind: .iPhone, publicKey: NoisePrivateKey().publicKey, at: time)

        try state.removeDevice(device.id)

        #expect(state.devices == [other])
        #expect(throws: StateError.deviceNotFound) {
            try state.removeDevice(device.id)
        }
    }

    @Test func theStateKeepsTheLastTimeOfADevice() {
        var state = state()
        let device = state.addDevice(name: "iPad", kind: .iPad, publicKey: NoisePrivateKey().publicKey, at: time)

        state.deviceWasSeen(device.id, at: time.addingTimeInterval(60.4))
        state.deviceWasSeen(UUID(), at: time)

        #expect(state.devices.map(\.lastSeen) == [time.addingTimeInterval(60)])
    }

    @Test func aStateFileKeepsTheDevices() throws {
        var state = state()
        state.addDevice(name: "iPhone", kind: .iPhone, publicKey: NoisePrivateKey().publicKey, at: time)
        state.settings.listensOnVPN = true

        let again = try JSONDecoder().decode(HavenState.self, from: try JSONEncoder().encode(state))

        #expect(again == state)
    }

    @Test func aStateFileOfAnOlderVersionHasNoDevicesAndListensOnNoNetwork() throws {
        let stored = try JSONEncoder().encode(state())
        var fields = try #require(try JSONSerialization.jsonObject(with: stored) as? [String: Any])
        fields["devices"] = nil
        fields["settings"] = ["keepsMacAwake": false]
        let older = try JSONSerialization.data(withJSONObject: fields)

        let state = try JSONDecoder().decode(HavenState.self, from: older)

        #expect(state.devices.isEmpty)
        #expect(state.settings == HavenSettings(keepsMacAwake: false, listensOnHomeNetwork: false, listensOnVPN: false))
    }

    @Test func aClientGetsADeviceWithoutItsKey() throws {
        var state = state()
        let stored = state.addDevice(name: "iPhone", kind: .iPhone, publicKey: NoisePrivateKey().publicKey, at: time)

        let device = Device(stored, isConnected: true)
        let text = String(decoding: try JSONEncoder().encode(device), as: UTF8.self)

        #expect(device == Device(id: stored.id, name: "iPhone", kind: .iPhone, isConnected: true, lastSeen: nil))
        #expect(!text.contains(stored.publicKey.text))
    }
}
