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

// A program that answers in the place of a Haven, as somebody who saw the code of the pairing can do.
private final class FalseHaven {
    let key = NoisePrivateKey()
    let address = NetworkAddress("127.0.0.1")!
    let port: UInt16
    private let listener: Int32

    init() throws {
        listener = try TCPSocket.listen(on: address, port: 0)
        port = try TCPSocket.port(of: listener)
    }

    deinit {
        Descriptor.close(listener)
    }

    func invitation(code: [UInt8]) -> PairingInvitation {
        PairingInvitation(
            haven: HavenInfo(id: UUID(), name: "MacBook"),
            key: key.publicKey,
            addresses: [HavenAddress(kind: .homeNetwork, address: address)],
            port: port,
            code: Data(code).base64EncodedString(),
            showsCheckNumber: true,
            takesCommitment: true
        )
    }

    func accept() throws -> FalseConnection {
        Descriptor.waitUntilReadable(listener, milliseconds: 5000)
        return FalseConnection(descriptor: try #require(try TCPSocket.accept(listener)).descriptor)
    }
}

private final class FalseConnection {
    private let descriptor: Int32
    private var frames = NoiseFrameReader()
    private var decoder = LinkDecoder()
    private var transport: NoiseTransport?

    init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    deinit {
        Descriptor.close(descriptor)
    }

    var handshakeHash: [UInt8] {
        transport?.handshakeHash ?? []
    }

    // Nil when nothing arrives in the time, or when the other side closed the connection.
    func frame(milliseconds: Int32 = 5000) -> [UInt8]? {
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            if let frame = frames.next() {
                return frame
            }
            guard Descriptor.waitUntilReadable(descriptor, milliseconds: milliseconds), case .bytes(let count) = Descriptor.read(descriptor, into: &buffer) else {
                return nil
            }
            frames.append(Array(buffer[..<count]))
        }
    }

    func write(_ bytes: [UInt8]) throws {
        try Descriptor.writeAll(descriptor, bytes)
    }

    func doTheHandshake(key: NoisePrivateKey, code: [UInt8]) throws {
        var server = try SecureLinkServer(opening: try #require(frame()), kind: .pairing, key: key, code: code)
        let answer = try server.answer()
        try write(answer.bytes)
        transport = answer.transport
    }

    func message(milliseconds: Int32 = 5000) throws -> LinkMessage? {
        while true {
            if let message = try decoder.next() {
                return message
            }
            guard let frame = frame(milliseconds: milliseconds) else {
                return nil
            }
            decoder.append(try #require(try transport?.open(frame)))
        }
    }

    func send(_ message: LinkMessage) throws {
        try write(try #require(try transport?.seal(LinkFrame.encode(message))))
    }
}

// A new device that did the handshake with the daemon and can say anything after it.
private final class NewDevice {
    let handshakeHash: [UInt8]
    private let descriptor: Int32
    private var decoder = LinkDecoder()

    init(of invitation: PairingInvitation) throws {
        let reached = try SecurePipe.reach(DeviceRoute(invitation: invitation, key: NoisePrivateKey()), code: invitation.codeBytes)
        descriptor = reached.descriptor
        handshakeHash = reached.handshakeHash
    }

    deinit {
        Descriptor.close(descriptor)
    }

    func send(_ messages: LinkMessage...) throws {
        try write(messages.flatMap(LinkFrame.encode))
    }

    func write(_ bytes: [UInt8]) throws {
        try Descriptor.writeAll(descriptor, bytes)
    }

    func sayHello(name: String = "iPhone", commitment: Data?) throws {
        try send(.hello(LinkHello(client: .portal, name: name, device: .iPhone, showsCheckNumber: true, knowsSharing: true, checkNumberCommitment: commitment)))
    }

    // Afterward, Haven waits for the value of this device.
    @discardableResult func sayHelloAndTakeTheValueOfHaven(name: String = "iPhone", for value: CheckNumberValue = CheckNumberValue()) throws -> CheckNumberValue {
        try sayHello(name: name, commitment: value.commitment(handshakeHash: handshakeHash))
        return try valueOfHaven()
    }

    func valueOfHaven() throws -> CheckNumberValue {
        guard case .checkNumberValueOfHaven(let value) = try nextMessage() else {
            throw ConnectionError.closed
        }
        return value
    }

    func nextMessage(timeout: Int32 = 5000) throws -> LinkMessage {
        try SocketReading.nextMessage(from: descriptor, &decoder, timeout: timeout)
    }
}

// The two values from which Haven and Portal make the check number.
struct CheckNumberLinkTests {
    private func candidate(of test: DeviceTestHaven, seconds: Double, from start: Int = 0) throws -> PairingChange? {
        try test.app.wait(seconds: seconds, from: start) { message -> PairingChange? in
            guard case .pairingChanged(let change) = message, change.state == .waitsForConfirmation else {
                return nil
            }
            return change
        }
    }

    @Test func portalKeepsItsValueUntilTheValueOfHavenArrived() throws {
        let haven = try FalseHaven()
        let code = SecureLink.newCode()
        let invitation = haven.invitation(code: code)
        let numbers = Recorder<CheckNumber?>()
        let pairing = DevicePairing()
        let portal = Background { try pairing.run(with: invitation, key: NoisePrivateKey(), name: "iPhone", device: .iPhone, timeout: 5000) { numbers.add($0) } }
        let connection = try haven.accept()
        try connection.doTheHandshake(key: haven.key, code: code)

        guard case .hello(let hello) = try connection.message() else {
            Issue.record("Portal sent no hello.")
            return
        }
        let early = try connection.message(milliseconds: 500)
        let numbersBeforeTheValue = numbers.all
        let valueOfHaven = CheckNumberValue()
        try connection.send(.checkNumberValueOfHaven(valueOfHaven))
        guard case .checkNumberValueOfPortal(let valueOfPortal) = try connection.message() else {
            Issue.record("Portal sent no value.")
            return
        }
        usleep(200_000)
        pairing.cancel()
        _ = try? portal.value()

        #expect(early == nil)
        #expect(numbersBeforeTheValue.isEmpty)
        #expect(hello.checkNumberCommitment == valueOfPortal.commitment(handshakeHash: connection.handshakeHash))
        #expect(numbers.all == [CheckNumber(handshakeHash: connection.handshakeHash, ofPortal: valueOfPortal, ofHaven: valueOfHaven)])
    }

    // "No answer" would tell the user that nobody confirmed the device, and nobody was asked.
    @Test func aHavenThatSendsNoValueCountsAsALostConnection() throws {
        let haven = try FalseHaven()
        let code = SecureLink.newCode()
        let invitation = haven.invitation(code: code)
        let numbers = Recorder<CheckNumber?>()
        let portal = Background {
            try DevicePairing().run(with: invitation, key: NoisePrivateKey(), name: "iPhone", device: .iPhone, valueTimeout: 300) { numbers.add($0) }
        }
        let connection = try haven.accept()
        try connection.doTheHandshake(key: haven.key, code: code)

        #expect(throws: ConnectionError.closed) {
            _ = try portal.value()
        }
        #expect(numbers.all.isEmpty)
    }

    @Test func aDeviceWithADifferentValueThanItsCommitmentIsNeverShown() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let device = try NewDevice(of: try test.startPairing().invitation)

        try device.sayHelloAndTakeTheValueOfHaven()
        try device.send(.checkNumberValueOfPortal(CheckNumberValue()))

        #expect(throws: ConnectionError.closed) {
            _ = try device.nextMessage()
        }
        #expect(try candidate(of: test, seconds: 0.5) == nil)
    }

    @Test(arguments: [31, 33])
    func aCommitmentOfADifferentLengthNeverFits(_ length: Int) throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let device = try NewDevice(of: try test.startPairing().invitation)
        let value = CheckNumberValue()
        let commitment = value.commitment(handshakeHash: device.handshakeHash)

        try device.sayHello(commitment: Data((commitment + [0]).prefix(length)))
        _ = try device.valueOfHaven()
        try device.send(.checkNumberValueOfPortal(value))

        #expect(throws: ConnectionError.closed) {
            _ = try device.nextMessage()
        }
        #expect(try candidate(of: test, seconds: 0.5) == nil)
    }

    @Test(arguments: ["{\"value\":\"AAAA\"}", "{\"value\":\"***\"}", "{}"])
    func aValueThatIsNotValidEndsOnlyTheConnectionOfTheDevice(_ content: String) throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let invitation = try test.startPairing().invitation
        let device = try NewDevice(of: invitation)

        try device.sayHelloAndTakeTheValueOfHaven()
        try device.write(WireFrame.frame(type: LinkType.checkNumberValueOfPortal.rawValue, Array(content.utf8)))

        #expect(throws: ConnectionError.closed) {
            _ = try device.nextMessage()
        }
        let next = try NewDevice(of: invitation)
        try next.sayHello(name: "next", commitment: nil)
        #expect(try candidate(of: test, seconds: 5)?.deviceName == "next")
    }

    @Test func aValueBeforeTheHelloEndsTheConnection() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let device = try NewDevice(of: try test.startPairing().invitation)

        try device.send(.checkNumberValueOfPortal(CheckNumberValue()))

        #expect(throws: ConnectionError.closed) {
            _ = try device.nextMessage()
        }
        #expect(try candidate(of: test, seconds: 0.5) == nil)
    }

    @Test(arguments: [false, true])
    func aValueThatHavenDoesNotWaitForEndsTheConnection(isTheSecondOne: Bool) throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let device = try NewDevice(of: try test.startPairing().invitation)
        let value = CheckNumberValue()

        if isTheSecondOne {
            try device.sayHelloAndTakeTheValueOfHaven(for: value)
            try device.send(.checkNumberValueOfPortal(value))
        } else {
            try device.sayHello(commitment: nil)
        }
        _ = try #require(try candidate(of: test, seconds: 5))
        try device.send(.checkNumberValueOfPortal(value))

        #expect(throws: ConnectionError.closed) {
            _ = try device.nextMessage()
        }
        let click = test.app.nextRequest()
        try test.app.send(.confirmPairing(ConfirmPairing(request: click, accepted: true)))
        #expect(try test.app.failure(click)?.reason == PairingError.noDeviceWaits.description)
        #expect(test.haven.storedState()?.devices == [])
    }

    // The user sees no device and no number yet. So a click for it must not add the device.
    @Test func aDeviceThatDidNotSendItsValueCannotBeConfirmed() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let device = try NewDevice(of: try test.startPairing().invitation)
        try device.sayHelloAndTakeTheValueOfHaven()

        let click = test.app.nextRequest()
        try test.app.send(.confirmPairing(ConfirmPairing(request: click, accepted: true)))
        let refusal = try #require(try test.app.failure(click))

        #expect(refusal.reason == PairingError.noDeviceWaits.description)
        #expect(try candidate(of: test, seconds: 0.5) == nil)
        #expect(test.haven.storedState()?.devices == [])
    }

    @Test func aDeviceThatSendsNoValueLosesItsConnectionAfterTenSeconds() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let invitation = try test.startPairing().invitation
        let device = try NewDevice(of: invitation)
        try device.sayHelloAndTakeTheValueOfHaven()
        let start = ContinuousClock.now

        #expect(throws: ConnectionError.closed) {
            _ = try device.nextMessage(timeout: 20_000)
        }

        #expect(ContinuousClock.now - start > .seconds(9))
        let next = try NewDevice(of: invitation)
        try next.sayHello(name: "next", commitment: nil)
        #expect(try candidate(of: test, seconds: 5)?.deviceName == "next")
    }

    @Test func onlyTheFirstDeviceThatSendsItsValueIsShown() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let invitation = try test.startPairing().invitation
        let slow = try NewDevice(of: invitation)
        let fast = try NewDevice(of: invitation)
        let slowValue = CheckNumberValue()
        let fastValue = CheckNumberValue()
        try slow.sayHelloAndTakeTheValueOfHaven(name: "slow", for: slowValue)
        let valueForFast = try fast.sayHelloAndTakeTheValueOfHaven(name: "fast", for: fastValue)

        try fast.send(.checkNumberValueOfPortal(fastValue))
        let shown = try #require(try candidate(of: test, seconds: 5))
        let afterTheFirst = test.app.received.count
        try slow.send(.checkNumberValueOfPortal(slowValue))

        #expect(throws: ConnectionError.closed) {
            _ = try slow.nextMessage()
        }
        #expect(try candidate(of: test, seconds: 0.5, from: afterTheFirst) == nil)
        _ = try #require(try test.confirm(true))
        #expect(shown.deviceName == "fast")
        #expect(shown.checkNumber == CheckNumber(handshakeHash: fast.handshakeHash, ofPortal: fastValue, ofHaven: valueForFast))
        #expect(test.haven.storedState()?.devices.map(\.name) == ["fast"])
    }

    private enum EndOfACode: CaseIterable {
        case theWindowCloses
        case aNewCodeShows
        case aDifferentDeviceIsConfirmed

        var reason: String {
            switch self {
            case .theWindowCloses: "\"Add a device\" was closed on the Mac."
            case .aNewCodeShows, .aDifferentDeviceIsConfirmed: ReasonForAPerson.codeNoLongerWorks
            }
        }
    }

    @Test(arguments: EndOfACode.allCases)
    private func aDeviceBetweenTheTwoValuesHearsWhyTheCodeStopped(_ end: EndOfACode) throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let invitation = try test.startPairing().invitation
        let device = try NewDevice(of: invitation)
        let value = CheckNumberValue()
        try device.sayHelloAndTakeTheValueOfHaven(for: value)
        let other = try NewDevice(of: invitation)

        switch end {
        case .theWindowCloses:
            let request = test.app.nextRequest()
            try test.app.send(.cancelPairing(CancelPairing(request: request)))
            _ = try #require(try test.app.done(request))
        case .aNewCodeShows:
            _ = try test.startPairing()
        case .aDifferentDeviceIsConfirmed:
            try other.sayHello(name: "other", commitment: nil)
            _ = try #require(try candidate(of: test, seconds: 5))
            _ = try #require(try test.confirm(true))
        }
        let afterTheEnd = test.app.received.count
        try? device.send(.checkNumberValueOfPortal(value))

        #expect(try device.nextMessage() == .refused(LinkRefusal(reason: end.reason)))
        #expect(throws: ConnectionError.closed) {
            _ = try device.nextMessage()
        }
        #expect(try candidate(of: test, seconds: 0.5, from: afterTheEnd) == nil)
    }

    private enum LastStep: CaseIterable {
        case handshake
        case hello
    }

    // An older Portal knows its number after the handshake. So a device that stops there counts too. Its one
    // byte is no message, and it proves the key. Without it, Haven blocks the address of this test.
    @Test(arguments: LastStep.allCases)
    private func theCodeStopsAfterTenDevicesThatLeave(after lastStep: LastStep) throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let invitation = try test.startPairing().invitation
        for _ in 0..<10 {
            let device = try NewDevice(of: invitation)
            switch lastStep {
            case .handshake: try device.write([1])
            case .hello: try device.sayHelloAndTakeTheValueOfHaven()
            }
        }
        let stoppedTooEarly = try test.app.wait(seconds: 0.5) { message -> PairingChange? in
            guard case .pairingChanged(let change) = message, change.state == .stopped else {
                return nil
            }
            return change
        }

        #expect(stoppedTooEarly == nil)
        #expect(throws: DeviceRouteError.notAccepted) {
            _ = try NewDevice(of: invitation)
        }
        #expect(try test.pairingChange(.stopped) != nil)
        #expect(try candidate(of: test, seconds: 0.2) == nil)
    }

    // Haven has 16 places for connections that it does not know yet.
    @Test func aDeviceBetweenTheTwoValuesKeepsAPlaceOfAStranger() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let invitation = try test.startPairing().invitation
        let address = try #require(invitation.addresses.first?.address)
        let devices = try (0..<10).map { _ in try NewDevice(of: invitation) }
        for device in devices {
            try device.sayHelloAndTakeTheValueOfHaven()
        }

        let silent = try (0..<7).map { _ in try TCPSocket.connect(to: address, port: invitation.port, milliseconds: 3000) }
        defer { silent.forEach(Descriptor.close) }
        let last = try #require(silent.last)

        #expect(Descriptor.waitUntilReadable(last, milliseconds: 1000))
        #expect(!Descriptor.waitUntilReadable(silent[5], milliseconds: 0))
        withExtendedLifetime(devices) {}
    }

    @Test func aDeviceOfAnOlderPortalKeepsTheNumberOfTheConnection() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let device = try NewDevice(of: try test.startPairing().invitation)

        try device.sayHello(commitment: nil)
        let change = try #require(try candidate(of: test, seconds: 5))

        #expect(change.checkNumber == CheckNumber(handshakeHash: device.handshakeHash))
    }

    // Somebody between Portal and Haven has the code. They pass the commitment and the values on, to get the
    // same number on the two screens. The commitment has the hash of the connection of Portal, so Haven
    // refuses it.
    @Test func aCommitmentThatSomebodyPassesOnIsRefused() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let real = try test.startPairing().invitation
        let between = try FalseHaven()
        let code = SecureLink.newCode()
        let pairing = DevicePairing()
        let invitation = between.invitation(code: code)
        let portal = Background { try pairing.run(with: invitation, key: NoisePrivateKey(), name: "MacBook", device: .mac, timeout: 5000) }
        let toPortal = try between.accept()
        try toPortal.doTheHandshake(key: between.key, code: code)
        let toHaven = try NewDevice(of: real)

        try toHaven.send(try #require(try toPortal.message()))
        try toPortal.send(.checkNumberValueOfHaven(try toHaven.valueOfHaven()))
        try toHaven.send(try #require(try toPortal.message()))
        let shown = try candidate(of: test, seconds: 1)
        pairing.cancel()
        _ = try? portal.value()

        #expect(shown == nil)
    }

    // An older Haven gives the code its answer and says nothing about a commitment.
    @Test func aMacDoesNotPairWithSixNumbersWithoutACommitment() throws {
        let haven = try FalseHaven()
        let address = haven.address
        let port = haven.port
        let mac = Background { try CodePairingRoute.invitation(address: address, port: port, code: "123456") }
        let connection = try haven.accept()
        let server = try CodePairingServer(opening: try #require(connection.frame()), code: "123456")
        try connection.write(server.offer)
        let contact = HavenContact(
            haven: HavenInfo(id: UUID(), name: "MacBook"),
            key: haven.key.publicKey,
            addresses: [HavenAddress(kind: .homeNetwork, address: address)],
            port: port,
            showsCheckNumber: true
        )

        try connection.write(try server.result(answer: try #require(connection.frame()), contact: contact).bytes)

        #expect(throws: CodePairingRouteError.havenIsTooOld) {
            _ = try mac.value()
        }
    }

    @Test func theSearchTellsThatTheHavenIsTooOld() throws {
        let directory = MemoryDirectory()
        let announcer = PairingAnnouncer(type: "_haven-pair-test._tcp", directory: directory) { _ in }
        announcer.announce(port: 42836)
        let search = CodePairingSearch(type: "_haven-pair-test._tcp", directory: directory, searchTime: .seconds(2)) { _, _ in
            throw CodePairingRouteError.havenIsTooOld
        }

        #expect(throws: CodePairingSearchError.havenIsTooOld) {
            _ = try search.invitation(code: "123456")
        }
    }
}
