import Darwin
import Foundation
import HavenTestSupport
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenNoise
@testable import HavenWire

// Work on a different thread, with its result for the test. A new device waits in its connect
// until the user confirms it. So the connect cannot be on the thread of the test.
final class Background<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<Value, any Error>?

    init(_ work: @escaping @Sendable () throws -> Value) {
        Thread.detachNewThread { [self] in
            let outcome = Result { try work() }
            lock.lock()
            result = outcome
            lock.unlock()
        }
    }

    // Nil when the work is not done in the given time.
    func value(seconds: Double = 10) throws -> Value? {
        let deadline = Date.now.addingTimeInterval(seconds)
        while true {
            lock.lock()
            let outcome = result
            lock.unlock()
            if let outcome {
                return try outcome.get()
            }
            guard Date.now < deadline else {
                return nil
            }
            usleep(10_000)
        }
    }
}

final class DeviceTestHaven {
    struct Paired {
        let client: TestClient
        let route: DeviceRoute
        let id: UUID
    }

    let haven: TestHaven
    let daemon: Process
    let app: TestClient

    // A step that fails after the start of the daemon must not leave the daemon and its folder.
    init() throws {
        haven = try TestHaven()
        daemon = try haven.startDaemon(forDevices: true)
        do {
            app = try haven.client("Haven app", app: .havenApp)
            try app.send(.watch)
            _ = try app.state()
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

    func startPairing() throws -> LinkPairing {
        let request = app.nextRequest()
        let start = app.received.count
        try app.send(.startPairing(StartPairing(request: request)))
        return try #require(try app.wait(from: start) { message -> LinkPairing? in
            guard case .pairing(let pairing) = message, pairing.request == request else {
                return nil
            }
            return pairing
        })
    }

    func withAWrongCode(_ invitation: PairingInvitation) -> PairingInvitation {
        var wrong = invitation
        wrong.code = Data(SecureLink.newCode()).base64EncodedString()
        return wrong
    }

    func pairing(with invitation: PairingInvitation, key: NoisePrivateKey = NoisePrivateKey(), name: String = "iPhone", kind: DeviceKind = .iPhone) -> Background<TestClient> {
        Background { try TestClient(pairingWith: invitation, key: key, name: name, kind: kind) }
    }

    func pairingChange(_ state: PairingChange.State, from start: Int = 0) throws -> PairingChange? {
        try app.wait(from: start) { message -> PairingChange? in
            guard case .pairingChanged(let change) = message, change.state == state else {
                return nil
            }
            return change
        }
    }

    func confirm(_ accepted: Bool) throws -> LinkDone? {
        let request = app.nextRequest()
        try app.send(.confirmPairing(ConfirmPairing(request: request, accepted: accepted)))
        return try app.done(request)
    }

    func device(_ id: UUID, seconds: Double = 10, from start: Int = 0, where match: @escaping (Device) -> Bool) throws -> Device? {
        try app.wait(seconds: seconds, from: start) { message -> Device? in
            guard case .deviceChanged(let device) = message, device.id == id, match(device) else {
                return nil
            }
            return device
        }
    }

    func pair(name: String = "iPhone", kind: DeviceKind = .iPhone) throws -> Paired {
        let invitation = try startPairing().invitation
        let key = NoisePrivateKey()
        let start = app.received.count
        let waiting = pairing(with: invitation, key: key, name: name, kind: kind)
        _ = try #require(try pairingChange(.waitsForConfirmation, from: start))
        let id = try #require(try confirm(true)?.device)
        return Paired(client: try #require(try waiting.value()), route: DeviceRoute(invitation: invitation, key: key), id: id)
    }
}

struct DeviceLinkTests {
    private func output(of window: KeeperConnection, until marker: String, seconds: Double = 30) throws -> [UInt8] {
        let deadline = Date.now.addingTimeInterval(seconds)
        var output: [UInt8] = []
        while Date.now < deadline {
            guard case .output(let bytes) = try window.nextMessage(timeout: 5000) else {
                continue
            }
            output += bytes
            if String(decoding: output.suffix(200), as: UTF8.self).contains(marker) {
                break
            }
        }
        return output
    }

    @Test func aNewDeviceConnectsAfterTheUserConfirmsItAtTheMac() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let pairing = try test.startPairing()
        let key = NoisePrivateKey()

        let waiting = test.pairing(with: pairing.invitation, key: key, name: "iPhone of Tim")
        let change = try #require(try test.pairingChange(.waitsForConfirmation))
        let beforeTheConfirmation = try waiting.value(seconds: 0.3)
        let devicesBeforeTheConfirmation = test.haven.storedState()?.devices
        let done = try #require(try test.confirm(true))
        let device = try #require(try waiting.value())
        try device.send(.watch)
        let state = try #require(try device.state())

        let stored = try #require(test.haven.storedState())
        #expect(change.deviceName == "iPhone of Tim")
        #expect(change.deviceKind == .iPhone)
        #expect(beforeTheConfirmation == nil)
        #expect(devicesBeforeTheConfirmation == [])
        #expect(pairing.invitation.haven == stored.haven)
        #expect(pairing.expiresAt > .now.addingTimeInterval(290))
        #expect(pairing.expiresAt < .now.addingTimeInterval(301))
        #expect(device.haven == stored.haven)
        #expect(device.connection.welcome.addresses == pairing.invitation.addresses)
        #expect(device.connection.welcome.port == pairing.invitation.port)
        #expect(device.connection.welcome.macKind != nil)
        #expect(stored.devices.map(\.id) == [done.device])
        #expect(stored.devices.map(\.publicKey) == [key.publicKey])
        #expect(stored.devices.map(\.name) == ["iPhone of Tim"])
        #expect(state.devices == [Device(id: stored.devices[0].id, name: "iPhone of Tim", kind: .iPhone, isConnected: true)])
        #expect(state.projects == stored.projects)
        #expect(try test.device(stored.devices[0].id) { $0.isConnected } != nil)
    }

    @Test func theMacAndTheDeviceShowTheSameNumber() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let pairing = try test.startPairing().invitation
        let invitation = try #require(PairingInvitation(link: pairing.link(), variant: .current))
        let numbers = Recorder<CheckNumber?>()

        let waiting = Background {
            try DevicePairing().run(with: invitation, key: NoisePrivateKey(), name: "iPhone", device: .iPhone, timeout: 10_000) { numbers.add($0) }
        }
        let change = try #require(try test.pairingChange(.waitsForConfirmation))
        _ = try #require(try test.confirm(true))
        _ = try #require(try waiting.value())

        #expect(invitation.showsCheckNumber == true)
        #expect(invitation.takesCommitment == true)
        #expect(change.checkNumber != nil)
        #expect(numbers.all == [change.checkNumber])
    }

    @Test func aDeviceWithAnOlderPortalHasNoNumber() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let invitation = try test.startPairing().invitation
        let descriptor = try SecurePipe.open(DeviceRoute(invitation: invitation, key: NoisePrivateKey()), code: invitation.codeBytes)
        defer { Descriptor.close(descriptor) }

        try Descriptor.writeAll(descriptor, LinkFrame.encode(.hello(LinkHello(client: .portal, name: "iPhone", device: .iPhone))))
        let change = try #require(try test.pairingChange(.waitsForConfirmation))

        #expect(change.deviceName == "iPhone")
        #expect(change.checkNumber == nil)
    }

    @Test func aPortalShowsNoNumberForAnOlderHaven() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        var invitation = try test.startPairing().invitation
        invitation.showsCheckNumber = nil
        invitation.takesCommitment = nil
        let numbers = Recorder<CheckNumber?>()

        let ofAnOlderHaven = invitation
        let waiting = Background {
            try DevicePairing().run(with: ofAnOlderHaven, key: NoisePrivateKey(), name: "iPhone", device: .iPhone, timeout: 10_000) { numbers.add($0) }
        }
        _ = try #require(try test.pairingChange(.waitsForConfirmation))
        _ = try #require(try test.confirm(true))
        _ = try #require(try waiting.value())

        #expect(numbers.all == [nil])
    }

    // The QR code has the real key of the Haven, so nobody can answer in its place.
    @Test func theQRCodeOfAHavenWithoutACommitmentStillGivesTheSameNumber() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        var invitation = try test.startPairing().invitation
        invitation.takesCommitment = nil
        let numbers = Recorder<CheckNumber?>()

        let ofAnOlderHaven = invitation
        let waiting = Background {
            try DevicePairing().run(with: ofAnOlderHaven, key: NoisePrivateKey(), name: "iPhone", device: .iPhone, timeout: 10_000) { numbers.add($0) }
        }
        let change = try #require(try test.pairingChange(.waitsForConfirmation))
        _ = try #require(try test.confirm(true))
        _ = try #require(try waiting.value())

        #expect(change.checkNumber != nil)
        #expect(numbers.all == [change.checkNumber])
    }

    // The first device goes away and a second one uses the same code while the user moves to the button.
    @Test func theClickForOneDeviceDoesNotConfirmTheNextOne() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let invitation = try test.startPairing().invitation
        let firstPairing = DevicePairing()
        let first = Background { try firstPairing.run(with: invitation, key: NoisePrivateKey(), name: "iPhone", device: .iPhone, timeout: 10_000) }
        let seen = try #require(try test.pairingChange(.waitsForConfirmation))
        let start = test.app.received.count
        firstPairing.cancel()
        _ = try? first.value()
        _ = try #require(try test.pairingChange(.waitsForDevice, from: start))
        let second = test.pairing(with: invitation, name: "iPhone")
        let next = try #require(try test.pairingChange(.waitsForConfirmation, from: start))

        let late = test.app.nextRequest()
        try test.app.send(.confirmPairing(ConfirmPairing(request: late, accepted: true, candidate: seen.candidate)))
        let refusal = try #require(try test.app.failure(late))
        let devicesAfterTheLateClick = test.haven.storedState()?.devices
        let click = test.app.nextRequest()
        try test.app.send(.confirmPairing(ConfirmPairing(request: click, accepted: true, candidate: next.candidate)))
        _ = try #require(try test.app.done(click))

        #expect(seen.checkNumber != next.checkNumber)
        #expect(refusal.reason == PairingError.aDifferentDeviceWaits.description)
        #expect(devicesAfterTheLateClick == [])
        #expect(try second.value() != nil)
        #expect(test.haven.storedState()?.devices.count == 1)
    }

    @Test func theHavenAppPairsADeviceThroughItsConnection() async throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let app = HavenConnection(socket: test.haven.paths.daemonSocket, client: .havenApp, name: "Haven app", retryDelay: 0.2)
        let snapshots = Recorder<HavenSnapshot>()
        let changes = Recorder<PairingChange>()
        app.onChange = { snapshots.add($0) }
        app.onPairingChange = { changes.add($0) }
        defer { app.stop() }
        app.start()
        _ = try test.haven.wait { snapshots.last?.isLoaded == true }
        let networks = snapshots.last?.networks

        let pairing = try await app.startPairing()
        let invitation = try #require(PairingInvitation(link: pairing.invitation.link()))
        let waiting = test.pairing(with: invitation, name: "iPad", kind: .iPad)
        let waits = try test.haven.wait { changes.last?.state == .waitsForConfirmation }
        let id = try #require(try await app.confirmPairing(true))
        let device = try #require(try waiting.value())
        let listed = try test.haven.wait { snapshots.last?.devices.first?.isConnected == true }
        try await app.checkNetworks()
        try await app.removeDevice(id)
        let removed = try test.haven.wait { snapshots.last?.devices.isEmpty == true }

        #expect(networks == [HavenNetwork(kind: .homeNetwork, address: NetworkAddress("127.0.0.1")!, interface: "lo0", isListening: true)])
        #expect(waits)
        #expect(changes.last?.deviceName == "iPad")
        #expect(changes.last?.deviceKind == .iPad)
        #expect(device.haven == test.haven.storedState()?.haven)
        #expect(listed)
        #expect(removed)
        #expect(test.haven.storedState()?.devices == [])
    }

    @Test func aDeviceDoesNotGetTheNetworksOfTheMac() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let paired = try test.pair()

        try paired.client.send(.watch)
        let state = try #require(try paired.client.state())

        #expect(state.networks == [])
        #expect(state.devices.count == 1)
    }

    @Test func aPairedDeviceConnectsAgainWithoutACode() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        var paired: DeviceTestHaven.Paired? = try test.pair(name: "iPad", kind: .iPad)
        let route = try #require(paired?.route)
        let id = try #require(paired?.id)
        let start = test.app.received.count

        paired = nil
        let left = try #require(try test.device(id, from: start) { !$0.isConnected })
        let again = try TestClient(route: route, name: "iPad", kind: .iPad)
        let back = try test.device(id, from: start) { $0.isConnected }

        #expect(left.lastSeen != nil)
        #expect(left.kind == .iPad)
        #expect(again.haven == test.haven.storedState()?.haven)
        #expect(back != nil)
        #expect(test.haven.storedState()?.devices.count == 1)
    }

    @Test func thePortalConnectionOfAPairedDeviceFollowsTheHaven() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let paired = try test.pair()
        let connection = HavenConnection(route: paired.route, name: "iPhone", device: .iPhone, retryDelay: 0.2)
        let snapshots = Recorder<HavenSnapshot>()
        let addresses = Recorder<NetworkAddress?>()
        connection.onChange = { snapshots.add($0) }
        connection.onAddress = { addresses.add($0) }
        defer { connection.stop() }

        connection.start()
        let loaded = try test.haven.wait { snapshots.last?.isLoaded == true }
        let project = try #require(try test.app.addProject("Shop", folder: test.haven.folder("user/shop")))
        let followed = try test.haven.wait { snapshots.last?.project(project) != nil }

        #expect(loaded)
        #expect(followed)
        #expect(addresses.all == [paired.route.addresses[0]])
        #expect(snapshots.last?.devices.map(\.id) == [paired.id])
        #expect(snapshots.last?.port == paired.route.port)
        #expect(snapshots.last?.localName?.hasSuffix(".local") == true)
    }

    @Test func aDeviceFindsAMacWithANewAddressByItsLocalName() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        var route = try test.pair().route
        let addressNow = try #require(route.addresses.first)
        route.addresses = [NetworkAddress("240.0.0.1")!]
        route.localName = "localhost"
        let connection = HavenConnection(route: route, name: "iPhone", device: .iPhone, retryDelay: 0.2)
        let snapshots = Recorder<HavenSnapshot>()
        let addresses = Recorder<NetworkAddress?>()
        connection.onChange = { snapshots.add($0) }
        connection.onAddress = { addresses.add($0) }
        defer { connection.stop() }

        connection.start()

        #expect(try test.haven.wait { snapshots.last?.isLoaded == true })
        #expect(addresses.all == [addressNow])
        #expect(snapshots.last?.addresses.map(\.address) == [addressNow])
    }

    @Test func aDeviceWithAKeyThatHavenDoesNotKnowGetsNoAnswer() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let paired = try test.pair()
        var stranger = paired.route
        stranger.key = NoisePrivateKey()

        #expect(throws: DeviceRouteError.notAccepted) {
            _ = try TestClient(route: stranger, name: "stranger")
        }
        #expect(test.daemon.isRunning)
    }

    @Test func aDeviceThatExpectsADifferentHavenGetsNoAnswer() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let paired = try test.pair()
        var route = paired.route
        route.haven = NoisePrivateKey().publicKey

        #expect(throws: DeviceRouteError.notAccepted) {
            _ = try TestClient(route: route, name: "iPhone")
        }
    }

    @Test func aNewDeviceWithoutAPairingAtTheMacGetsNoAnswer() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let invitation = try test.startPairing().invitation
        let request = test.app.nextRequest()
        try test.app.send(.cancelPairing(CancelPairing(request: request)))
        _ = try #require(try test.app.done(request))

        #expect(throws: DeviceRouteError.notAccepted) {
            _ = try TestClient(pairingWith: invitation, key: NoisePrivateKey(), name: "iPhone")
        }
        #expect(test.haven.storedState()?.devices == [])
    }

    @Test func aQRCodeWithoutACodeIsRefusedBeforeAConnection() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        var invitation = try test.startPairing().invitation
        invitation.code = "not a code"

        #expect(throws: DeviceRouteError.invitationNotValid) {
            _ = try TestClient(pairingWith: invitation, key: NoisePrivateKey(), name: "iPhone")
        }
    }

    @Test func wrongCodesOfAQRCodeDoNotStopThePairingOfTheUser() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let invitation = try test.startPairing().invitation

        for _ in 0..<Pairing.mostWrongTries {
            #expect(throws: DeviceRouteError.notAccepted) {
                _ = try TestClient(pairingWith: test.withAWrongCode(invitation), key: NoisePrivateKey(), name: "iPhone")
            }
        }
        let waiting = test.pairing(with: invitation, name: "mine")
        _ = try #require(try test.pairingChange(.waitsForConfirmation))
        _ = try #require(try test.confirm(true))
        _ = try #require(try waiting.value())

        #expect(test.haven.storedState()?.devices.map(\.name) == ["mine"])
    }

    // The code stops, and the device that had the code already still waits for the click.
    @Test func wrongCodesOfSixNumbersDoNotRefuseADeviceThatWaits() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let pairing = try test.startPairing()
        let address = try #require(pairing.invitation.addresses.first?.address)
        let wrongCode = pairing.macCode == "000000" ? "000001" : "000000"
        let waiting = test.pairing(with: pairing.invitation, name: "mine")
        _ = try #require(try test.pairingChange(.waitsForConfirmation))

        for _ in 0..<Pairing.mostWrongTries {
            #expect(throws: CodePairingRouteError.wrongCode) {
                _ = try CodePairingRoute.invitation(address: address, port: pairing.invitation.port, code: wrongCode)
            }
        }
        #expect(throws: DeviceRouteError.notAccepted) {
            _ = try TestClient(pairingWith: pairing.invitation, key: NoisePrivateKey(), name: "second")
        }
        _ = try #require(try test.confirm(true))
        _ = try #require(try waiting.value())

        #expect(test.haven.storedState()?.devices.map(\.name) == ["mine"])
    }

    // The others close much earlier than the first four. A device that sends its first message at once
    // can always connect, for example a Mac with many open sessions after a restart of Haven.
    @Test func fourConnectionsOfOneAddressCanWaitLongWithTheirFirstMessage() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let invitation = try test.startPairing().invitation
        let address = try #require(invitation.addresses.first?.address)
        var open: [Int32] = []
        defer { open.forEach(Descriptor.close) }

        for _ in 0..<6 {
            open.append(try TCPSocket.connect(to: address, port: invitation.port, milliseconds: 2000))
        }
        let waiting = test.pairing(with: invitation, name: "mine")
        _ = try #require(try test.pairingChange(.waitsForConfirmation))
        _ = try #require(try test.confirm(true))
        _ = try #require(try waiting.value())
        let hasAnEvent = [open[4], open[5]].map { Descriptor.waitUntilReadable($0, milliseconds: 5000) }

        var buffer = [UInt8](repeating: 0, count: 8)
        #expect(hasAnEvent == [true, true])
        #expect(Descriptor.read(open[4], into: &buffer) == .closed)
        #expect(Descriptor.read(open[5], into: &buffer) == .closed)
        #expect(open[..<4].allSatisfy { !Descriptor.waitUntilReadable($0, milliseconds: 0) })
        #expect(test.haven.storedState()?.devices.map(\.name) == ["mine"])
    }

    @Test func aDeviceConnectsToNoAddressOfTheInternet() throws {
        let route = DeviceRoute(addresses: [NetworkAddress("8.8.8.8")!], localName: nil, port: 42836, haven: NoisePrivateKey().publicKey, key: NoisePrivateKey())
        let clock = ContinuousClock()
        let start = clock.now

        #expect(throws: DeviceRouteError.notReachable) {
            _ = try HavenRoute.device(route).open()
        }
        // Without a try, there is no wait for an answer.
        #expect(clock.now - start < .seconds(1))
    }

    @Test func aCodeWorksForOneDevice() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let invitation = try test.startPairing().invitation
        let waiting = test.pairing(with: invitation, name: "first")
        _ = try #require(try test.pairingChange(.waitsForConfirmation))

        #expect(throws: DeviceRouteError.notAccepted) {
            _ = try TestClient(pairingWith: invitation, key: NoisePrivateKey(), name: "second")
        }
        _ = try #require(try test.confirm(true))
        _ = try #require(try waiting.value())
        #expect(throws: DeviceRouteError.notAccepted) {
            _ = try TestClient(pairingWith: invitation, key: NoisePrivateKey(), name: "second")
        }
        #expect(test.haven.storedState()?.devices.map(\.name) == ["first"])
    }

    @Test func aDeviceThatTheUserDoesNotConfirmGetsNoAccess() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let invitation = try test.startPairing().invitation
        let key = NoisePrivateKey()
        let waiting = test.pairing(with: invitation, key: key, name: "not mine")
        _ = try #require(try test.pairingChange(.waitsForConfirmation))

        let done = try #require(try test.confirm(false))

        #expect(done.device == nil)
        #expect(throws: ConnectionError.refused("This device wasn't confirmed on the Mac.")) {
            _ = try waiting.value()
        }
        #expect(throws: DeviceRouteError.notAccepted) {
            _ = try TestClient(route: DeviceRoute(invitation: invitation, key: key), name: "not mine")
        }
        #expect(throws: DeviceRouteError.notAccepted) {
            _ = try TestClient(pairingWith: invitation, key: key, name: "not mine")
        }
        #expect(test.haven.storedState()?.devices == [])
    }

    @Test func aDeviceThatWaitsIsRefusedWhenTheUserClosesAddADevice() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let invitation = try test.startPairing().invitation
        let waiting = test.pairing(with: invitation)
        _ = try #require(try test.pairingChange(.waitsForConfirmation))

        let request = test.app.nextRequest()
        try test.app.send(.cancelPairing(CancelPairing(request: request)))

        #expect(try test.app.done(request) != nil)
        #expect(throws: ConnectionError.refused("\"Add a device\" was closed on the Mac.")) {
            _ = try waiting.value()
        }
        let confirmation = test.app.nextRequest()
        try test.app.send(.confirmPairing(ConfirmPairing(request: confirmation, accepted: true)))
        #expect(try test.app.failure(confirmation)?.reason == PairingError.noDeviceWaits.description)
        #expect(test.haven.storedState()?.devices == [])
    }

    @Test func theMacSeesWhenTheDeviceThatWaitsGoesAway() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let invitation = try test.startPairing().invitation
        let key = NoisePrivateKey()
        let descriptor = try SecurePipe.open(DeviceRoute(invitation: invitation, key: key), code: invitation.codeBytes)
        try Descriptor.writeAll(descriptor, LinkFrame.encode(.hello(LinkHello(client: .portal, name: "iPhone", device: .iPhone))))
        _ = try #require(try test.pairingChange(.waitsForConfirmation))
        let start = test.app.received.count

        Descriptor.close(descriptor)
        let waitsAgain = try test.pairingChange(.waitsForDevice, from: start)
        let waiting = test.pairing(with: invitation, key: key)
        let secondTry = try test.pairingChange(.waitsForConfirmation, from: start)
        _ = try #require(try test.confirm(true))

        #expect(waitsAgain != nil)
        #expect(secondTry != nil)
        #expect(try waiting.value() != nil)
    }

    @Test func aPairingThatTheUserStopsOnTheDeviceLeavesTheMac() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let invitation = try test.startPairing().invitation
        let pairing = DevicePairing()
        let waiting = Background { try pairing.run(with: invitation, key: NoisePrivateKey(), name: "iPhone", device: .iPhone, timeout: 10_000) }
        _ = try #require(try test.pairingChange(.waitsForConfirmation))
        let start = test.app.received.count

        pairing.cancel()

        #expect(throws: CancellationError.self) {
            _ = try waiting.value()
        }
        #expect(try test.pairingChange(.waitsForDevice, from: start) != nil)
    }

    @Test func aPairingThatTheUserStoppedBeforeItsConnectionLeavesTheCodeForANewTry() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let invitation = try test.startPairing().invitation
        let key = NoisePrivateKey()
        let pairing = DevicePairing()
        pairing.cancel()

        #expect(throws: CancellationError.self) {
            _ = try pairing.run(with: invitation, key: key, name: "iPhone", device: .iPhone, timeout: 10_000)
        }
        let waiting = test.pairing(with: invitation, key: key)
        _ = try #require(try test.pairingChange(.waitsForConfirmation))
        _ = try #require(try test.confirm(true))
        #expect(try waiting.value() != nil)
    }

    @Test func aRemovedDeviceLosesItsConnectionAndCannotConnectAgain() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let paired = try test.pair()
        try paired.client.send(.watch)
        _ = try #require(try paired.client.state())
        let home = try #require(test.haven.storedState()?.projects.first)
        let session = try #require(try paired.client.startSession(in: home.id, size: test.haven.size))
        let window = try KeeperConnection.open(session: session, through: .device(paired.route), hello: Hello(kind: .terminal, size: test.haven.size))

        let request = test.app.nextRequest()
        try test.app.send(.removeDevice(RemoveDevice(request: request, device: paired.id)))
        _ = try #require(try test.app.done(request))
        let removal = try test.app.wait { message -> LinkRemoval? in
            guard case .removed(let removal) = message, removal.devices == [paired.id] else {
                return nil
            }
            return removal
        }

        #expect(removal != nil)
        #expect(throws: ConnectionError.closed) {
            while true {
                _ = try paired.client.connection.nextMessage(timeout: 5000)
            }
        }
        #expect(throws: ConnectionError.closed) {
            while true {
                _ = try window.nextMessage(timeout: 5000)
            }
        }
        #expect(throws: DeviceRouteError.notAccepted) {
            _ = try TestClient(route: paired.route, name: "iPhone")
        }
        #expect(test.haven.storedState()?.devices == [])
        #expect(test.haven.hasSocket(session))
    }

    @Test func aDeviceCanRemoveADifferentDevice() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let phone = try test.pair(name: "iPhone")
        let tablet = try test.pair(name: "iPad", kind: .iPad)

        let request = phone.client.nextRequest()
        try phone.client.send(.removeDevice(RemoveDevice(request: request, device: tablet.id)))

        #expect(try phone.client.done(request) != nil)
        #expect(throws: DeviceRouteError.notAccepted) {
            _ = try TestClient(route: tablet.route, name: "iPad", kind: .iPad)
        }
        #expect(test.haven.storedState()?.devices.map(\.id) == [phone.id])
    }

    @Test func aDeviceCannotAddADeviceAndCannotChangeTheNetworksOfHaven() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let paired = try test.pair()

        let pairingRequest = paired.client.nextRequest()
        try paired.client.send(.startPairing(StartPairing(request: pairingRequest)))
        let refusal = try paired.client.failure(pairingRequest)
        let confirmRequest = paired.client.nextRequest()
        try paired.client.send(.confirmPairing(ConfirmPairing(request: confirmRequest, accepted: true)))
        let secondRefusal = try paired.client.failure(confirmRequest)
        let settingsRequest = paired.client.nextRequest()
        try paired.client.send(.changeSettings(ChangeSettings(request: settingsRequest, settings: HavenSettings(awakeTime: .never, listensOnHomeNetwork: true, listensOnVPN: true))))
        _ = try #require(try paired.client.done(settingsRequest))

        #expect(refusal?.reason == "A device can only be added at the Mac with Haven.")
        #expect(secondRefusal?.reason == "A device can only be added at the Mac with Haven.")
        #expect(test.haven.storedState()?.settings == HavenSettings(awakeTime: .never, listensOnHomeNetwork: false, listensOnVPN: false))
    }

    @Test func aDeviceOpensASessionAndGetsItsOutput() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let paired = try test.pair()
        try paired.client.send(.watch)
        let folder = try test.haven.folder("user/shop")
        let project = try #require(try paired.client.addProject("Shop", folder: folder))
        let id = try #require(try paired.client.startSession(in: project, size: test.haven.size))

        let window = try KeeperConnection.open(session: id, through: .device(paired.route), hello: Hello(kind: .terminal, size: test.haven.size))
        try window.send(.input(Array("echo relay-$((40 + 2))\r".utf8)))
        let small = try window.waitForOutput(containing: "relay-42")
        try window.send(.input(Array("seq 1 40000; echo last-$((40 + 3))\r".utf8)))
        let large = try output(of: window, until: "last-43")

        #expect(small != nil)
        #expect(large.count > 250_000)
        #expect(String(decoding: large.suffix(200), as: UTF8.self).contains("39999\r\n40000\r\nlast-43"))
        #expect(window.session.id == id)
        #expect(try paired.client.session(id) { $0.windows == 1 } != nil)
    }

    @Test func aDeviceCannotOpenASessionBeforeTheUserConfirmedIt() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let home = try #require(test.haven.storedState()?.projects.first)
        let session = try #require(try test.app.startSession(in: home.id, size: test.haven.size))
        let invitation = try test.startPairing().invitation
        let descriptor = try SecurePipe.open(DeviceRoute(invitation: invitation, key: NoisePrivateKey()), code: invitation.codeBytes)
        defer { Descriptor.close(descriptor) }
        var decoder = LinkDecoder()

        try Descriptor.writeAll(descriptor, LinkFrame.encode(.openSession(OpenSession(session: session))))

        #expect(throws: ConnectionError.closed) {
            _ = try SocketReading.nextMessage(from: descriptor, &decoder, timeout: 5000)
        }
        #expect(test.haven.storedState()?.devices == [])
    }

    @Test func manyRefusalsOfAPairedDeviceDoNotBlockItsAddress() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let paired = try test.pair()

        for _ in 0..<TryLimiter.mostFailures + 2 {
            #expect(throws: ConnectionError.refused("This session no longer exists.")) {
                _ = try KeeperConnection.open(session: .random(), through: .device(paired.route), hello: Hello(kind: .terminal, size: test.haven.size))
            }
        }

        #expect(try TestClient(route: paired.route, name: "iPhone").haven == test.haven.storedState()?.haven)
    }

    @Test func tooManyTriesOfAStrangerBlockItsAddressForATime() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let paired = try test.pair()
        var stranger = paired.route
        stranger.key = NoisePrivateKey()

        for _ in 0..<TryLimiter.mostFailures {
            #expect(throws: DeviceRouteError.notAccepted) {
                _ = try TestClient(route: stranger, name: "stranger")
            }
        }

        try paired.client.send(.watch)
        #expect(throws: DeviceRouteError.self) {
            _ = try TestClient(route: paired.route, name: "iPhone")
        }
        #expect(try paired.client.state() != nil)
        #expect(test.daemon.isRunning)
    }

    @Test func aDeviceThatHavenDoesNotAcceptDoesNotTryAgainEachFewSeconds() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let paired = try test.pair()
        var removed = paired.route
        removed.key = NoisePrivateKey()
        let connection = HavenConnection(route: removed, name: "iPhone", device: .iPhone, retryDelay: 0.05)
        let statuses = Recorder<HavenConnection.Status>()
        connection.onStatus = { statuses.add($0) }
        defer { connection.stop() }

        connection.start()
        let refused = try test.haven.wait { statuses.last == .refused(DeviceRouteError.notAccepted.description) }
        usleep(1_500_000)

        #expect(refused)
        #expect(try TestClient(route: paired.route, name: "iPhone").haven == test.haven.storedState()?.haven)
    }

    @Test func havenTellsADeviceItsIdInTheListOfDevices() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let paired = try test.pair()
        let connection = HavenConnection(route: paired.route, name: "iPhone", device: .iPhone, retryDelay: 0.2)
        let snapshots = Recorder<HavenSnapshot>()
        connection.onChange = { snapshots.add($0) }
        defer { connection.stop() }

        connection.start()
        let loaded = try test.haven.wait { snapshots.last?.isLoaded == true }

        #expect(loaded)
        #expect(paired.client.connection.welcome.device == paired.id)
        #expect(snapshots.last?.ownDevice == paired.id)
    }

    @Test func aTryOnRequestDoesNothingAfterHavenDidNotAcceptTheDevice() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let paired = try test.pair()
        var removed = paired.route
        removed.key = NoisePrivateKey()
        let connection = HavenConnection(route: removed, name: "iPhone", device: .iPhone, retryDelay: 0.05)
        let statuses = Recorder<HavenConnection.Status>()
        connection.onStatus = { statuses.add($0) }
        defer { connection.stop() }
        connection.start()
        let refused = try test.haven.wait { statuses.last == .refused(DeviceRouteError.notAccepted.description) }

        for _ in 0..<TryLimiter.mostFailures + 2 {
            connection.retryNow()
            usleep(30_000)
        }
        usleep(300_000)

        #expect(refused)
        #expect(statuses.all.filter { $0 == .connecting }.count == 1)
        #expect(try TestClient(route: paired.route, name: "iPhone").haven == test.haven.storedState()?.haven)
    }

    @Test func aStopAndAStartGiveNoNewTryAfterHavenDidNotAcceptTheDevice() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let paired = try test.pair()
        var removed = paired.route
        removed.key = NoisePrivateKey()
        let connection = HavenConnection(route: removed, name: "iPhone", device: .iPhone, retryDelay: 0.05)
        let statuses = Recorder<HavenConnection.Status>()
        connection.onStatus = { statuses.add($0) }
        defer { connection.stop() }
        connection.start()
        let refusal = HavenConnection.Status.refused(DeviceRouteError.notAccepted.description)
        let refused = try test.haven.wait { statuses.last == refusal }

        for _ in 0..<TryLimiter.mostFailures + 2 {
            connection.stop()
            connection.start()
            usleep(30_000)
        }
        usleep(300_000)

        #expect(refused)
        #expect(statuses.all.filter { $0 == .connecting }.count == 1)
        #expect(statuses.all.filter { $0 == refusal }.count == TryLimiter.mostFailures + 3)
        #expect(try TestClient(route: paired.route, name: "iPhone").haven == test.haven.storedState()?.haven)
    }

    @Test func moreRequestsDuringOneTryOnRequestGiveNoMoreTries() throws {
        let silent = try routeToAMacThatSendsNothing()
        defer { Descriptor.close(silent.listener) }
        let connection = HavenConnection(route: silent.route, name: "iPhone", device: .iPhone, retryDelay: 600)
        let statuses = Recorder<HavenConnection.Status>()
        connection.onStatus = { statuses.add($0) }
        defer { connection.stop() }
        let notReachable = HavenConnection.Status.offline(DeviceRouteError.notReachable.description)
        let timesNotReachable = { statuses.all.filter { $0 == notReachable }.count }
        connection.start()
        let offline = waitUntil { timesNotReachable() == 1 }

        for _ in 0..<5 {
            connection.retryNow()
            usleep(100_000)
        }
        let offlineAgain = waitUntil { timesNotReachable() == 2 }
        usleep(500_000)

        #expect(offline)
        #expect(offlineAgain)
        #expect(statuses.all.filter { $0 == .connecting }.count == 2)
        #expect(statuses.last == notReachable)
    }

    private func waitUntil(seconds: Double = 15, _ condition: () -> Bool) -> Bool {
        let deadline = Date.now.addingTimeInterval(seconds)
        while !condition() {
            guard Date.now < deadline else {
                return false
            }
            usleep(20_000)
        }
        return true
    }

    private func routeToAMacThatSendsNothing() throws -> (route: DeviceRoute, listener: Int32) {
        let thisMac = try #require(NetworkAddress("127.0.0.1"))
        let listener = try TCPSocket.listen(on: thisMac, port: 0)
        let route = DeviceRoute(addresses: [thisMac], port: try TCPSocket.port(of: listener), haven: NoisePrivateKey().publicKey, key: NoisePrivateKey())
        return (route, listener)
    }

    @Test func aStopDoesNotWaitForAConnectThatGetsNoAnswer() throws {
        let silent = try routeToAMacThatSendsNothing()
        defer { Descriptor.close(silent.listener) }
        let connection = HavenConnection(route: silent.route, name: "iPhone", device: .iPhone, retryDelay: 600)
        let statuses = Recorder<HavenConnection.Status>()
        connection.onStatus = { statuses.add($0) }
        connection.start()
        usleep(300_000)
        let clock = ContinuousClock()

        let timeOfTheStop = clock.measure { connection.stop() }
        usleep(5_500_000)

        #expect(timeOfTheStop < .seconds(1))
        #expect(statuses.all == [.connecting])
    }

    @Test func aStreamThatLeavesDoesNotWaitForAConnectThatGetsNoAnswer() throws {
        let silent = try routeToAMacThatSendsNothing()
        defer { Descriptor.close(silent.listener) }
        let stream = SessionStream(session: try #require(SessionID("abcdefgh")), route: .device(silent.route))
        let ends = Recorder<SessionStream.End>()
        stream.onEnd = { ends.add($0) }
        let size = TerminalSize.fallback
        stream.layoutChanged(to: size)
        stream.engineChanged(columns: size.columns, rows: size.rows)
        usleep(300_000)
        let clock = ContinuousClock()

        let timeOfTheLeave = clock.measure { stream.leave() }
        usleep(5_500_000)

        #expect(timeOfTheLeave < .seconds(1))
        #expect(ends.all.isEmpty)
    }

    @Test func theFirstMessageOfADeviceThatSomebodySendsAgainDoesNotCountAsAConnection() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        var paired: DeviceTestHaven.Paired? = try test.pair()
        let route = try #require(paired?.route)
        let id = try #require(paired?.id)
        let start = test.app.received.count
        paired = nil
        let left = try #require(try test.device(id, from: start) { !$0.isConnected })
        let afterTheDeviceLeft = test.app.received.count
        var client = try SecureLinkClient(key: route.key, haven: route.haven)
        var buffer = [UInt8](repeating: 0, count: 64)

        let descriptor = try TCPSocket.connect(to: route.addresses[0], port: route.port, milliseconds: 2000)
        try Descriptor.writeAll(descriptor, try client.opening())
        Descriptor.waitUntilReadable(descriptor, milliseconds: 5000)
        let answer = Descriptor.read(descriptor, into: &buffer)
        usleep(1_100_000)
        Descriptor.close(descriptor)
        let change = try test.device(id, seconds: 1, from: afterTheDeviceLeft) { _ in true }

        #expect(answer == .bytes(NoiseFrame.lengthBytes + SecureLink.answerLength))
        #expect(change == nil)
        #expect(test.haven.storedState()?.devices.map(\.lastSeen) == [left.lastSeen])
    }

    @Test func bytesThatAreNoFirstMessageGetNoAnswer() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let invitation = try test.startPairing().invitation
        let address = try #require(invitation.addresses.first?.address)
        let descriptor = try TCPSocket.connect(to: address, port: invitation.port, milliseconds: 2000)
        defer { Descriptor.close(descriptor) }
        var buffer = [UInt8](repeating: 0, count: 64)

        try Descriptor.writeAll(descriptor, LinkFrame.encode(.hello(LinkHello(client: .portal, name: "plain"))))
        Descriptor.waitUntilReadable(descriptor, milliseconds: 5000)
        let answer = Descriptor.read(descriptor, into: &buffer)

        #expect(answer == .closed || answer == .failed(ECONNRESET))
        #expect(test.daemon.isRunning)
        #expect(try test.pair().client.haven == test.haven.storedState()?.haven)
    }

    @Test func withoutANetworkInTheSettingsHavenStartsNoPairing() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let app = try haven.client("Haven app")

        try app.send(.startPairing(StartPairing(request: 1)))

        #expect(try app.failure(1)?.reason == DeviceAccessError.noAddress.description)
    }

    @Test func theDevicesAreStillPairedAfterARestartOfHaven() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        var store: HavenStore? = try haven.store()
        let key = NoisePrivateKey().publicKey
        let device = try #require(try store?.update { $0.addDevice(name: "iPhone", kind: .iPhone, publicKey: key, at: .now) })
        store = nil
        try HavenKeyStore.folder(haven.paths.support).save(HavenKeys(devices: [key]))

        let daemon = try haven.startDaemon(forDevices: true)
        defer { haven.stop(daemon) }
        let app = try haven.client("Haven app")
        try app.send(.watch)

        #expect(try app.state()?.devices == [Device(id: device.id, name: "iPhone", kind: .iPhone, isConnected: false)])
    }
}

struct DeviceRouteTests {
    private let home = NetworkAddress("192.168.1.20")!
    private let vpn = NetworkAddress("100.64.0.10")!

    @Test func theRouteOfAQRCodeTriesTheHomeNetworkFirst() {
        let key = NoisePrivateKey()
        let invitation = PairingInvitation(
            haven: HavenInfo(id: UUID(), name: "MacBook"),
            key: NoisePrivateKey().publicKey,
            addresses: [HavenAddress(kind: .vpn, address: vpn), HavenAddress(kind: .homeNetwork, address: home)],
            port: 42836,
            code: Data(SecureLink.newCode()).base64EncodedString()
        )

        let route = DeviceRoute(invitation: invitation, key: key)

        #expect(route.addresses == [home, vpn])
        #expect(route.port == 42836)
        #expect(route.haven == invitation.key)
        #expect(route.key.publicKey == key.publicKey)
        #expect(invitation.codeBytes?.count == SecureLink.codeLength)
    }

    @Test func theRouteOfTheAddressesThatHavenSentTriesTheHomeNetworkFirst() {
        let sent = [HavenAddress(kind: .vpn, address: vpn), HavenAddress(kind: .homeNetwork, address: home)]

        let route = DeviceRoute(addresses: sent, port: 42837, haven: NoisePrivateKey().publicKey, key: NoisePrivateKey())

        #expect(route.addresses == [home, vpn])
        #expect(route.port == 42837)
    }

    @Test func theNextAddressGetsATryWhenAMacOnTheFirstAddressGivesNoAnswer() throws {
        let tried = Recorder<NetworkAddress>()

        let result = try SecurePipe.firstThatWorks([home, vpn]) { address -> String in
            tried.add(address)
            guard address == vpn else {
                throw DeviceRouteError.notAccepted
            }
            return "connected"
        }

        #expect(result == "connected")
        #expect(tried.all == [home, vpn])
    }

    @Test func theFirstAddressThatWorksStopsTheTries() throws {
        let tried = Recorder<NetworkAddress>()

        _ = try SecurePipe.firstThatWorks([home, vpn]) { tried.add($0) }

        #expect(tried.all == [home])
    }

    @Test func anAddressThatTheMacHasNowGoesBeforeTheStoredAddressesThatAreLeft() throws {
        let tried = Recorder<NetworkAddress>()
        let new = NetworkAddress("192.168.1.99")!

        let result = try SecurePipe.firstThatWorks([home, vpn], addressNow: { alreadyTried, _ in
            alreadyTried.contains(home) && !alreadyTried.contains(new) ? new : nil
        }) { address -> String in
            tried.add(address)
            guard address == new else {
                throw SystemError("connect", code: ETIMEDOUT)
            }
            return "connected"
        }

        #expect(result == "connected")
        #expect(tried.all == [home, new])
    }

    @Test func theSearchForANewAddressWaitsOnlyWhenNoStoredAddressIsLeft() {
        let waits = Recorder<Bool>()
        let tried = Recorder<NetworkAddress>()

        #expect(throws: DeviceRouteError.notReachable) {
            try SecurePipe.firstThatWorks([home, home, vpn], addressNow: { _, waitsNow in
                waits.add(waitsNow)
                return nil
            }) { address -> Void in
                tried.add(address)
                throw SystemError("connect", code: ETIMEDOUT)
            }
        }

        #expect(tried.all == [home, vpn])
        #expect(waits.all == [false, false, false, false, true])
    }

    @Test(arguments: ["user17.example.com", "example.com.local", "local", ".local", "a b.local", "MacBook.local.", ""])
    func portalLooksUpNoNameOutsideTheLocalNetwork(_ name: String) {
        #expect(LocalNameLookup(name) == nil)
    }

    @Test func aNameThatNoMacHasGivesNoAddress() throws {
        let lookup = try #require(LocalNameLookup("no-mac-has-this-name-\(UUID().uuidString.prefix(8)).local"))
        defer { lookup.cancel() }
        let clock = ContinuousClock()
        let start = clock.now

        #expect(lookup.address(otherThan: [], waits: false) == nil)
        #expect(start.duration(to: clock.now) < .seconds(1))
        #expect(lookup.address(otherThan: [], waits: true) == nil)
        #expect(start.duration(to: clock.now) < .seconds(10))
    }

    @Test func withoutAnAddressThatWorksTheErrorSaysIfAMacAnswered() {
        #expect(throws: DeviceRouteError.notAccepted) {
            try SecurePipe.firstThatWorks([home, vpn]) { address -> Void in
                throw address == home ? DeviceRouteError.notAccepted : DeviceRouteError.notReachable
            }
        }
        #expect(throws: DeviceRouteError.differentHaven) {
            try SecurePipe.firstThatWorks([home, vpn]) { address -> Void in
                if address == home {
                    throw DeviceRouteError.differentHaven
                }
                throw SystemError("connect", code: ECONNREFUSED)
            }
        }
        #expect(throws: DeviceRouteError.notReachable) {
            try SecurePipe.firstThatWorks([home, vpn]) { _ -> Void in throw SystemError("connect", code: ECONNREFUSED) }
        }
        #expect(throws: DeviceRouteError.notReachable) {
            try SecurePipe.firstThatWorks([]) { _ in }
        }
    }
}
