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
        let store = HavenKeyStore.folder(folder.appending(path: "support"))

        let first = try store.loadOrCreate(devicesOfBefore: [NoisePrivateKey().publicKey])
        let second = try store.loadOrCreate(devicesOfBefore: [NoisePrivateKey().publicKey])

        let file = folder.appending(path: "support/connection-keys-2")
        let permissions = try FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false))[.posixPermissions] as? Int
        #expect(first.key.publicKey == second.key.publicKey)
        #expect(first.devices.isEmpty)
        #expect(second.devices.isEmpty)
        #expect(permissions == 0o600)
    }

    @Test func theKeysOfAnOlderHavenMoveOneTime() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let device = NoisePrivateKey().publicKey
        let person = NoisePrivateKey().publicKey
        let earlier = HavenKeys(devices: [device], people: [person])
        let file = folder.appending(path: "connection-keys")
        try JSONEncoder().encode(earlier).write(to: file)

        let moved = try HavenKeyStore.folder(folder).loadOrCreate()

        #expect(moved.key.publicKey == earlier.key.publicKey)
        #expect(moved.devices == [device])
        #expect(moved.people == [person])
        #expect(!moved.isNew)
        #expect(!FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
    }

    @Test func theKeysThatAnOlderHavenWritesLaterDoNotCount() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = HavenKeyStore.folder(folder)
        let keys = try store.loadOrCreate()
        let file = folder.appending(path: "connection-keys")
        try JSONEncoder().encode(HavenKeys(devices: [NoisePrivateKey().publicKey])).write(to: file)

        let next = try store.loadOrCreate()

        #expect(next.key.publicKey == keys.key.publicKey)
        #expect(next.devices.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
    }

    @Test func theSessionsOfBeforeTheUpdateCountOnlyAtTheFirstStart() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = HavenKeyStore.folder(folder)
        let first = SessionID.random()
        let second = SessionID.random()

        #expect(try store.olderSessions(running: [first, second]) == [first, second])
        _ = try store.loadOrCreate()

        #expect(try store.olderSessions(running: [first, .random()]) == [first])
        #expect(try store.olderSessions(running: [first, second]) == [first])
        #expect(try store.olderSessions(running: []) == [])
        #expect(try store.olderSessions(running: [first]) == [])
    }

    @Test func aSessionWithASocketDoesNotCountWhenTheListIsGoneAfterTheFirstStart() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = HavenKeyStore.folder(folder)
        _ = try store.loadOrCreate()

        #expect(try store.olderSessions(running: [.random()]).isEmpty)
    }

    @Test(arguments: ["connection-key", "connection-keys", "connection-keys-2"])
    func aKeyFileThatIsNotValidIsNotReplaced(_ name: String) throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: name)
        try Data("not a key".utf8).write(to: file)

        #expect(throws: HavenKeyError.keyNotValid) {
            _ = try HavenKeyStore.folder(folder).loadOrCreate()
        }
        #expect(try String(contentsOf: file, encoding: .utf8) == "not a key")
    }

    @Test func theKeyOfAnOlderHavenStaysWithItsDevicesOneTime() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let key = NoisePrivateKey()
        let device = NoisePrivateKey().publicKey
        let file = folder.appending(path: "connection-key")
        try Data(Data(key.bytes).base64EncodedString().utf8).write(to: file)
        let store = HavenKeyStore.folder(folder)

        let first = try store.loadOrCreate(devicesOfBefore: [device])
        let second = try store.loadOrCreate(devicesOfBefore: [device, NoisePrivateKey().publicKey])

        #expect(first.key.publicKey == key.publicKey)
        #expect(first.devices == [device])
        #expect(second.key.publicKey == key.publicKey)
        #expect(second.devices == [device])
        #expect(!FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
    }

    @Test func aBuildWithoutASignatureOrWithItsOwnHomeUsesAFile() {
        let paths = HavenPaths(home: URL(filePath: "/tmp/hv-test", directoryHint: .isDirectory))
        let file = HavenKeyStore.folder(paths.support)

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
            let store = HavenKeyStore.folder(folder)
            key = try store.loadOrCreate().key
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

        // The exchange of a Mac that typed this code. Nil when Haven gave no answer to the first
        // or to the second message of the Mac.
        func exchange(code: String, haven: HavenInfo, now: ContinuousClock.Instant) throws -> PairingInvitation? {
            var mac = CodePairingClient(code: code)
            let opening = Array(try mac.opening().dropFirst(NoiseFrame.lengthBytes))
            guard let exchange = access.startExchange(opening, now: now) else {
                return nil
            }
            let answer = Array(try mac.answer(offer: Array(exchange.offer.dropFirst(NoiseFrame.lengthBytes))).dropFirst(NoiseFrame.lengthBytes))
            guard let result = access.finishExchange(exchange, answer: answer, haven: haven, now: now) else {
                return nil
            }
            return try mac.invitation(result: Array(result.dropFirst(NoiseFrame.lengthBytes)))
        }

        func wrongCode() throws -> String {
            let code = try #require(access.macCode)
            return code == "000000" ? "000001" : "000000"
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
        let access = DeviceAccess(keyStore: .folder(folder), fixedAddress: nil, port: 0, log: { _ in })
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
        let access = DeviceAccess(keyStore: .folder(folder), fixedAddress: nil, port: 0, log: { _ in })

        access.update(settings: HavenSettings(), local: [wifi, vpn])

        #expect(access.descriptors.isEmpty)
        #expect(throws: DeviceAccessError.noAddress) {
            _ = try access.startPairing(haven: haven, now: clock.now)
        }
    }

    @Test func havenStopsToListenWhenTheSettingGoesOffOrTheAddressIsGone() throws {
        let folder = TestHome.make().home
        defer { try? FileManager.default.removeItem(at: folder) }
        let access = DeviceAccess(keyStore: .folder(folder), fixedAddress: nil, port: 0, log: { _ in })
        defer { access.close() }
        let loopback = try #require(NetworkAddress("127.0.0.1"))
        let home = [LocalAddress(address: loopback, interface: "en0", isTunnel: false)]
        let on = HavenSettings(listensOnHomeNetwork: true)

        let closedAtTheStart = access.update(settings: on, local: home)
        let listeners = access.descriptors.count
        let addresses = access.addresses
        let localName = access.localName
        let closedWithoutAChange = access.update(settings: on, local: home)
        let closedWithTheSettingOff = access.update(settings: HavenSettings(), local: home)
        let listenersWithTheSettingOff = access.descriptors.count
        access.update(settings: on, local: home)
        let closedWithoutTheAddress = access.update(settings: on, local: [])

        #expect(closedAtTheStart == [])
        #expect(listeners == 1)
        #expect(addresses == [HavenAddress(kind: .homeNetwork, address: loopback)])
        #expect(localName?.hasSuffix(".local") == true)
        #expect(access.localName == nil)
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

    // Nobody can guess the code of a QR code. So these messages must not stop the pairing of the user.
    @Test func wrongCodesOfAQRCodeDoNotStopTheCode() throws {
        let fixture = try Fixture()
        let start = clock.now
        let code = try fixture.code(of: try fixture.access.startPairing(haven: haven, now: start))

        for _ in 0..<Pairing.mostWrongTries * 2 {
            #expect(fixture.access.admit(try fixture.opening(of: NoisePrivateKey(), code: SecureLink.newCode()), isPaired: { _ in false }, now: start) == nil)
        }

        #expect(!fixture.access.pairingHasTooManyWrongTries)
        #expect(fixture.access.admit(try fixture.opening(of: NoisePrivateKey(), code: code), isPaired: { _ in false }, now: start) != nil)
    }

    @Test func anEndedPairingAcceptsNoDevice() throws {
        let fixture = try Fixture()
        let start = clock.now
        let code = try fixture.code(of: try fixture.access.startPairing(haven: haven, now: start))

        fixture.access.endPairing()

        #expect(fixture.access.admit(try fixture.opening(of: NoisePrivateKey(), code: code), isPaired: { _ in false }, now: start) == nil)
    }

    // MARK: - A Mac with the code of 6 numbers

    @Test func aMacWithTheCodeOfSixNumbersGetsWhatTheQRCodeHolds() throws {
        let fixture = try Fixture()
        let start = clock.now
        let haven = haven
        let withoutACode = fixture.access.macCode
        let invitation = try fixture.access.startPairing(haven: haven, now: start)
        let code = try #require(fixture.access.macCode)

        let ofTheMac = try #require(try fixture.exchange(code: code, haven: haven, now: start))

        #expect(withoutACode == nil)
        #expect(CodePairing.isCode(code))
        #expect(ofTheMac.haven == haven)
        #expect(ofTheMac.key == fixture.key.publicKey)
        #expect(ofTheMac.addresses == invitation.addresses)
        #expect(ofTheMac.port == invitation.port)
        #expect(ofTheMac.code != invitation.code)
        #expect(!fixture.access.pairingHasTooManyWrongTries)
    }

    @Test func thePairingCodeOfAnExchangeWorksForOneConnection() throws {
        let fixture = try Fixture()
        let start = clock.now
        _ = try fixture.access.startPairing(haven: haven, now: start)
        let macCode = try #require(fixture.access.macCode)
        let ofTheMac = try #require(try fixture.exchange(code: macCode, haven: haven, now: start))
        let code = try fixture.code(of: ofTheMac)
        let mac = NoisePrivateKey()

        let first = fixture.access.admit(try fixture.opening(of: mac, code: code), isPaired: { _ in false }, now: start + .seconds(1))
        let second = fixture.access.admit(try fixture.opening(of: NoisePrivateKey(), code: code), isPaired: { _ in false }, now: start + .seconds(2))

        #expect(first?.isNew == true)
        #expect(first?.device == mac.publicKey)
        #expect(second == nil)
    }

    @Test func thePairingCodeOfAnExchangeStopsAfterOneMinute() throws {
        let fixture = try Fixture()
        let start = clock.now
        _ = try fixture.access.startPairing(haven: haven, now: start)
        let macCode = try #require(fixture.access.macCode)
        let ofTheMac = try #require(try fixture.exchange(code: macCode, haven: haven, now: start))
        let code = try fixture.code(of: ofTheMac)

        let tooLate = fixture.access.admit(try fixture.opening(of: NoisePrivateKey(), code: code), isPaired: { _ in false }, now: start + Pairing.exchangedCodeLifetime)
        let inTime = fixture.access.admit(try fixture.opening(of: NoisePrivateKey(), code: code), isPaired: { _ in false }, now: start + Pairing.exchangedCodeLifetime - .seconds(1))

        #expect(tooLate == nil)
        #expect(inTime?.isNew == true)
    }

    @Test func theQRCodeStillWorksNextToTheCodeOfSixNumbers() throws {
        let fixture = try Fixture()
        let start = clock.now
        let invitation = try fixture.access.startPairing(haven: haven, now: start)
        let macCode = try #require(fixture.access.macCode)
        _ = try #require(try fixture.exchange(code: macCode, haven: haven, now: start))

        let iPhone = fixture.access.admit(try fixture.opening(of: NoisePrivateKey(), code: try fixture.code(of: invitation)), isPaired: { _ in false }, now: start)

        #expect(iPhone?.isNew == true)
    }

    @Test func aCodeOfSixNumbersIsForOneMac() throws {
        let fixture = try Fixture()
        let start = clock.now
        _ = try fixture.access.startPairing(haven: haven, now: start)
        let code = try #require(fixture.access.macCode)

        let first = try fixture.exchange(code: code, haven: haven, now: start)
        let second = try fixture.exchange(code: code, haven: haven, now: start)

        #expect(first != nil)
        #expect(second == nil)
    }

    @Test func aMacWithAWrongCodeGetsNoAnswerAndIsOneWrongTry() throws {
        let fixture = try Fixture()
        let start = clock.now
        _ = try fixture.access.startPairing(haven: haven, now: start)
        let code = try #require(fixture.access.macCode)

        for _ in 0..<Pairing.mostWrongTries - 1 {
            #expect(try fixture.exchange(code: try fixture.wrongCode(), haven: haven, now: start) == nil)
        }
        let beforeTheLastTry = fixture.access.pairingHasTooManyWrongTries
        #expect(try fixture.exchange(code: try fixture.wrongCode(), haven: haven, now: start) == nil)

        #expect(!beforeTheLastTry)
        #expect(fixture.access.pairingHasTooManyWrongTries)
        #expect(try fixture.exchange(code: code, haven: haven, now: start) == nil)
    }

    @Test func wrongCodesOfSixNumbersAlsoStopTheQRCode() throws {
        let fixture = try Fixture()
        let start = clock.now
        let invitation = try fixture.access.startPairing(haven: haven, now: start)
        let code = try #require(fixture.access.macCode)

        for _ in 0..<Pairing.mostWrongTries {
            _ = try fixture.exchange(code: try fixture.wrongCode(), haven: haven, now: start)
        }

        #expect(fixture.access.pairingHasTooManyWrongTries)
        #expect(try fixture.exchange(code: code, haven: haven, now: start) == nil)
        #expect(fixture.access.admit(try fixture.opening(of: NoisePrivateKey(), code: try fixture.code(of: invitation)), isPaired: { _ in false }, now: start) == nil)
    }

    @Test func withoutACodeThatWorksAMacGetsNoAnswer() throws {
        let fixture = try Fixture()
        let start = clock.now
        let withoutAPairing = try fixture.exchange(code: "123456", haven: haven, now: start)
        _ = try fixture.access.startPairing(haven: haven, now: start)
        let code = try #require(fixture.access.macCode)

        let withAnOldCode = try fixture.exchange(code: code, haven: haven, now: start + Pairing.lifetime)
        fixture.access.endPairing()
        let afterTheEnd = try fixture.exchange(code: code, haven: haven, now: start)

        #expect(withoutAPairing == nil)
        #expect(withAnOldCode == nil)
        #expect(afterTheEnd == nil)
    }

    @Test func aNewCodeStopsTheExchangeOfTheCodeBeforeIt() throws {
        let fixture = try Fixture()
        let start = clock.now
        _ = try fixture.access.startPairing(haven: haven, now: start)
        var mac = CodePairingClient(code: try #require(fixture.access.macCode))
        let exchange = try #require(fixture.access.startExchange(Array(try mac.opening().dropFirst(NoiseFrame.lengthBytes)), now: start))
        let answer = Array(try mac.answer(offer: Array(exchange.offer.dropFirst(NoiseFrame.lengthBytes))).dropFirst(NoiseFrame.lengthBytes))

        _ = try fixture.access.startPairing(haven: haven, now: start)
        let result = fixture.access.finishExchange(exchange, answer: answer, haven: haven, now: start)

        #expect(result == nil)
        // The Mac had the code that showed at its start. So this is no wrong try of the new code.
        #expect(try fixture.exchange(code: try #require(fixture.access.macCode), haven: haven, now: start) != nil)
    }

    @Test func eachPairingHasANewCodeOfSixNumbers() throws {
        let fixture = try Fixture()
        var codes: Set<String> = []

        for _ in 0..<20 {
            _ = try fixture.access.startPairing(haven: haven, now: clock.now)
            codes.insert(try #require(fixture.access.macCode))
        }

        #expect(codes.count > 15)
    }
}

extension DeviceAccess.Admission: Equatable {
    public static func == (first: DeviceAccess.Admission, second: DeviceAccess.Admission) -> Bool {
        first.answer == second.answer && first.device == second.device && first.isNew == second.isNew
    }
}
