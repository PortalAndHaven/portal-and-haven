import Foundation
import HavenTestSupport
import Testing
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenNoise
@testable import HavenWire

struct PairingTests {
    private let clock = ContinuousClock()

    @Test func aCodeWorksForFiveMinutes() {
        let start = clock.now
        let pairing = Pairing(now: start)

        #expect(pairing.accepts(now: start))
        #expect(pairing.accepts(now: start + .seconds(299)))
        #expect(!pairing.accepts(now: start + .seconds(300)))
        #expect(pairing.code.count == SecureLink.codeLength)
    }

    @Test func aCodeStopsAfterFiveWrongTries() {
        let start = clock.now
        var pairing = Pairing(now: start)

        for _ in 0..<4 {
            pairing.countWrongTry()
        }
        let afterFour = pairing.accepts(now: start)
        pairing.countWrongTry()

        #expect(afterFour)
        #expect(!pairing.accepts(now: start))
        #expect(pairing.hasTooManyWrongTries)
    }

    @Test func anAddressWithTooManyFailedTriesMustWait() throws {
        let start = clock.now
        let address = try #require(NetworkAddress("192.168.1.50"))
        let other = try #require(NetworkAddress("192.168.1.51"))
        var limiter = TryLimiter()

        for _ in 0..<TryLimiter.mostFailures - 1 {
            limiter.countFailure(of: address, now: start)
        }
        let beforeTheLast = limiter.isBlocked(address, now: start)
        limiter.countFailure(of: address, now: start + .seconds(30))
        let afterTheLast = limiter.isBlocked(address, now: start + .seconds(31))
        let otherAddress = limiter.isBlocked(other, now: start + .seconds(31))
        let afterTheWait = limiter.isBlocked(address, now: start + .seconds(61))

        #expect(!beforeTheLast)
        #expect(afterTheLast)
        #expect(!otherAddress)
        #expect(!afterTheWait)
    }
}

struct HavenKeyStoreTests {
    private func folder() throws -> URL {
        let folder = TestHome.make().home
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func theFirstReadMakesAKeyAndTheNextReadGivesTheSameKey() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "support/connection-key")
        let store = HavenKeyStore.file(file)

        let first = try store.loadOrCreate()
        let second = try store.loadOrCreate()

        let permissions = try FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false))[.posixPermissions] as? Int
        #expect(first.publicKey == second.publicKey)
        #expect(permissions == 0o600)
    }

    @Test func aKeyFileThatIsNotValidIsNotReplaced() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "connection-key")
        try Data("not a key".utf8).write(to: file)

        #expect(throws: HavenKeyError.keyNotValid) {
            _ = try HavenKeyStore.file(file).loadOrCreate()
        }
        #expect(try String(contentsOf: file, encoding: .utf8) == "not a key")
    }

    @Test func aBuildWithoutASignatureOrWithItsOwnHomeUsesAFile() {
        let paths = HavenPaths(home: URL(filePath: "/tmp/hv-test", directoryHint: .isDirectory))
        let file = HavenKeyStore.file(paths.support.appending(path: "connection-key"))

        #expect(HavenKeyStore.standard(paths: paths, environment: [:], team: nil) == file)
        #expect(HavenKeyStore.standard(paths: paths, environment: [HavenVariable.home: "/tmp/hv-test"], team: "TEAM") == file)
        #expect(HavenKeyStore.standard(paths: paths, environment: [:], team: "TEAM") == .keychain(service: HavenIdentifiers.daemon))
    }
}

struct DeviceAccessTests {
    private let clock = ContinuousClock()
    private let wifi = LocalAddress(address: NetworkAddress("192.168.1.20")!, interface: "en0", isTunnel: false)
    private let cable = LocalAddress(address: NetworkAddress("10.0.0.7")!, interface: "en5", isTunnel: false)
    private let vpn = LocalAddress(address: NetworkAddress("100.64.0.10")!, interface: "utun4", isTunnel: true)
    private let virtualMachine = LocalAddress(address: NetworkAddress("192.168.64.1")!, interface: "bridge100", isTunnel: false)

    private final class Fixture {
        let folder = TestHome.make().home
        let access: DeviceAccess
        let key: NoisePrivateKey

        init() throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let store = HavenKeyStore.file(folder.appending(path: "connection-key"))
            key = try store.loadOrCreate()
            access = DeviceAccess(keyStore: store, fixedAddress: DeviceAccess.FixedAddress("127.0.0.1:0"), port: 0, log: { _ in })
            access.update(settings: HavenSettings())
        }

        deinit {
            access.close()
            try? FileManager.default.removeItem(at: folder)
        }

        func opening(of device: NoisePrivateKey, code: [UInt8]? = nil, haven: NoisePublicKey? = nil) throws -> [UInt8] {
            var client = try SecureLinkClient(key: device, haven: haven ?? key.publicKey, code: code)
            return Array(try client.opening().dropFirst(NoiseFrame.lengthBytes))
        }

        func code(of invitation: PairingInvitation) throws -> [UInt8] {
            Array(try #require(Data(base64Encoded: invitation.code)))
        }
    }

    private var haven: HavenInfo { HavenInfo(id: UUID(), name: "Test Mac") }

    @Test func theSettingsChooseTheAddresses() {
        let local = [wifi, cable, vpn, virtualMachine]
        let home = [HavenAddress(kind: .homeNetwork, address: wifi.address), HavenAddress(kind: .homeNetwork, address: cable.address)]
        let tunnel = [HavenAddress(kind: .vpn, address: vpn.address)]

        #expect(DeviceAccess.addresses(settings: HavenSettings(), local: local) == [])
        #expect(DeviceAccess.addresses(settings: HavenSettings(listensOnHomeNetwork: true), local: local) == home)
        #expect(DeviceAccess.addresses(settings: HavenSettings(listensOnVPN: true), local: local) == tunnel)
        #expect(DeviceAccess.addresses(settings: HavenSettings(listensOnHomeNetwork: true, listensOnVPN: true), local: local) == home + tunnel)
    }

    @Test func theNetworksAreEachConnectionThatADeviceCanUse() {
        let networks = DeviceAccess.networks(local: [vpn, virtualMachine, wifi, cable])

        #expect(networks == [
            HavenNetwork(kind: .homeNetwork, address: wifi.address, interface: "en0", isListening: false),
            HavenNetwork(kind: .homeNetwork, address: cable.address, interface: "en5", isListening: false),
            HavenNetwork(kind: .vpn, address: vpn.address, interface: "utun4", isListening: false),
        ])
    }

    @Test func aNetworkShowsIfHavenListensOnIt() throws {
        let folder = TestHome.make().home
        defer { try? FileManager.default.removeItem(at: folder) }
        let access = DeviceAccess(keyStore: .file(folder.appending(path: "connection-key")), fixedAddress: nil, port: 0, log: { _ in })
        defer { access.close() }
        let loopback = try #require(NetworkAddress("127.0.0.1"))
        let local = [LocalAddress(address: loopback, interface: "en0", isTunnel: false)]
        let beforeTheFirstUpdate = access.networks

        access.update(settings: HavenSettings(), local: local)
        let withTheSettingOff = access.networks
        access.update(settings: HavenSettings(listensOnHomeNetwork: true), local: local)
        let withTheSettingOn = access.networks
        access.update(settings: HavenSettings(listensOnHomeNetwork: true), local: [])

        #expect(beforeTheFirstUpdate == [])
        #expect(withTheSettingOff == [HavenNetwork(kind: .homeNetwork, address: loopback, interface: "en0", isListening: false)])
        #expect(withTheSettingOn == [HavenNetwork(kind: .homeNetwork, address: loopback, interface: "en0", isListening: true)])
        #expect(access.networks == [])
    }

    @Test func theTextOfTheTestVariableGivesOneAddress() {
        #expect(DeviceAccess.FixedAddress("127.0.0.1:0")?.port == 0)
        #expect(DeviceAccess.FixedAddress("127.0.0.1:4000")?.address == NetworkAddress("127.0.0.1"))
        #expect(DeviceAccess.FixedAddress(nil) == nil)
        #expect(DeviceAccess.FixedAddress("127.0.0.1") == nil)
        #expect(DeviceAccess.FixedAddress("somewhere:80") == nil)
    }

    @Test func withoutASettingForItHavenListensOnNoNetwork() throws {
        let folder = TestHome.make().home
        defer { try? FileManager.default.removeItem(at: folder) }
        let access = DeviceAccess(keyStore: .file(folder.appending(path: "connection-key")), fixedAddress: nil, port: 0, log: { _ in })

        access.update(settings: HavenSettings(), local: [wifi, vpn])

        #expect(access.descriptors.isEmpty)
        #expect(throws: DeviceAccessError.noAddress) {
            _ = try access.startPairing(haven: haven, now: clock.now)
        }
    }

    @Test func havenStopsToListenWhenTheSettingGoesOffOrTheAddressIsGone() throws {
        let folder = TestHome.make().home
        defer { try? FileManager.default.removeItem(at: folder) }
        let access = DeviceAccess(keyStore: .file(folder.appending(path: "connection-key")), fixedAddress: nil, port: 0, log: { _ in })
        defer { access.close() }
        let loopback = try #require(NetworkAddress("127.0.0.1"))
        let home = [LocalAddress(address: loopback, interface: "en0", isTunnel: false)]
        let on = HavenSettings(listensOnHomeNetwork: true)

        let closedAtTheStart = access.update(settings: on, local: home)
        let listeners = access.descriptors.count
        let addresses = access.addresses
        let closedWithoutAChange = access.update(settings: on, local: home)
        let closedWithTheSettingOff = access.update(settings: HavenSettings(), local: home)
        let listenersWithTheSettingOff = access.descriptors.count
        access.update(settings: on, local: home)
        let closedWithoutTheAddress = access.update(settings: on, local: [])

        #expect(closedAtTheStart == [])
        #expect(listeners == 1)
        #expect(addresses == [HavenAddress(kind: .homeNetwork, address: loopback)])
        #expect(closedWithoutAChange == [])
        #expect(closedWithTheSettingOff == [loopback])
        #expect(listenersWithTheSettingOff == 0)
        #expect(closedWithoutTheAddress == [loopback])
        #expect(access.port == nil)
    }

    @Test func aDeviceThatHavenKnowsGetsAnAnswer() throws {
        let fixture = try Fixture()
        let device = NoisePrivateKey()

        let admission = try #require(fixture.access.admit(try fixture.opening(of: device), isPaired: { $0 == device.publicKey }, now: clock.now))

        #expect(admission.device == device.publicKey)
        #expect(!admission.isNew)
        #expect(admission.answer.count == NoiseFrame.lengthBytes + SecureLink.answerLength)
    }

    @Test func aDeviceThatHavenDoesNotKnowGetsNoAnswer() throws {
        let fixture = try Fixture()

        let admission = fixture.access.admit(try fixture.opening(of: NoisePrivateKey()), isPaired: { _ in false }, now: clock.now)

        #expect(admission == nil)
    }

    @Test func aFirstMessageForADifferentHavenGetsNoAnswer() throws {
        let fixture = try Fixture()
        let opening = try fixture.opening(of: NoisePrivateKey(), haven: NoisePrivateKey().publicKey)

        #expect(fixture.access.admit(opening, isPaired: { _ in true }, now: clock.now) == nil)
        #expect(fixture.access.admit([1, 2, 3], isPaired: { _ in true }, now: clock.now) == nil)
    }

    @Test func aNewDeviceGetsAnAnswerOnlyWithTheCodeOfThePairing() throws {
        let fixture = try Fixture()
        let device = NoisePrivateKey()
        let start = clock.now
        let withoutAPairing = fixture.access.admit(try fixture.opening(of: device, code: SecureLink.newCode()), isPaired: { _ in false }, now: start)
        let invitation = try fixture.access.startPairing(haven: haven, now: start)
        let code = try fixture.code(of: invitation)

        let withAWrongCode = fixture.access.admit(try fixture.opening(of: device, code: SecureLink.newCode()), isPaired: { _ in false }, now: start)
        let withTheCode = fixture.access.admit(try fixture.opening(of: device, code: code), isPaired: { _ in false }, now: start)

        #expect(withoutAPairing == nil)
        #expect(withAWrongCode == nil)
        #expect(withTheCode?.isNew == true)
        #expect(withTheCode?.device == device.publicKey)
        #expect(invitation.key == fixture.key.publicKey)
        #expect(invitation.addresses == [HavenAddress(kind: .homeNetwork, address: NetworkAddress("127.0.0.1")!)])
        #expect(invitation.port == fixture.access.port)
    }

    @Test func anOldCodeGetsNoAnswer() throws {
        let fixture = try Fixture()
        let start = clock.now
        let code = try fixture.code(of: try fixture.access.startPairing(haven: haven, now: start))
        let opening = try fixture.opening(of: NoisePrivateKey(), code: code)

        #expect(fixture.access.admit(opening, isPaired: { _ in false }, now: start + Pairing.lifetime) == nil)
        #expect(!fixture.access.acceptsNewDevice(now: start + Pairing.lifetime))
        #expect(fixture.access.acceptsNewDevice(now: start + .seconds(10)))
    }

    @Test func aNewCodeStopsTheCodeBeforeIt() throws {
        let fixture = try Fixture()
        let start = clock.now
        let first = try fixture.code(of: try fixture.access.startPairing(haven: haven, now: start))
        let second = try fixture.code(of: try fixture.access.startPairing(haven: haven, now: start))

        #expect(fixture.access.admit(try fixture.opening(of: NoisePrivateKey(), code: first), isPaired: { _ in false }, now: start) == nil)
        #expect(fixture.access.admit(try fixture.opening(of: NoisePrivateKey(), code: second), isPaired: { _ in false }, now: start) != nil)
    }

    @Test func fiveWrongCodesStopTheCode() throws {
        let fixture = try Fixture()
        let start = clock.now
        let code = try fixture.code(of: try fixture.access.startPairing(haven: haven, now: start))

        for _ in 0..<Pairing.mostWrongTries {
            _ = fixture.access.admit(try fixture.opening(of: NoisePrivateKey(), code: SecureLink.newCode()), isPaired: { _ in false }, now: start)
        }

        #expect(fixture.access.pairingHasTooManyWrongTries)
        #expect(fixture.access.admit(try fixture.opening(of: NoisePrivateKey(), code: code), isPaired: { _ in false }, now: start) == nil)
    }

    @Test func anEndedPairingAcceptsNoDevice() throws {
        let fixture = try Fixture()
        let start = clock.now
        let code = try fixture.code(of: try fixture.access.startPairing(haven: haven, now: start))

        fixture.access.endPairing()

        #expect(fixture.access.admit(try fixture.opening(of: NoisePrivateKey(), code: code), isPaired: { _ in false }, now: start) == nil)
    }
}

extension DeviceAccess.Admission: Equatable {
    public static func == (first: DeviceAccess.Admission, second: DeviceAccess.Admission) -> Bool {
        first.answer == second.answer && first.device == second.device && first.isNew == second.isNew
    }
}
