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

// A Mac that pairs with the code of 6 numbers, against the real daemon.
struct CodePairingLinkTests {
    private func invitation(from pairing: LinkPairing, code: String) throws -> PairingInvitation {
        let address = try #require(pairing.invitation.addresses.first?.address)
        return try CodePairingRoute.invitation(address: address, port: pairing.invitation.port, code: code)
    }

    private func wrongCode(for pairing: LinkPairing) -> String {
        pairing.macCode == "000000" ? "000001" : "000000"
    }

    // A Mac that sends its first message and gets the answer of Haven. The socket stays open.
    // Nil when Haven closed the connection without an answer.
    private func firstStep(of pairing: LinkPairing) throws -> Int32? {
        let address = try #require(pairing.invitation.addresses.first?.address)
        let descriptor = try TCPSocket.connect(to: address, port: pairing.invitation.port, milliseconds: 2000)
        var buffer = [UInt8](repeating: 0, count: 64)

        try Descriptor.writeAll(descriptor, try CodePairingClient(code: "123456").opening())
        Descriptor.waitUntilReadable(descriptor, milliseconds: 5000)
        guard Descriptor.read(descriptor, into: &buffer) == .bytes(NoiseFrame.lengthBytes + CodePairing.offerLength) else {
            Descriptor.close(descriptor)
            return nil
        }
        return descriptor
    }

    // The daemon sees the close of a connection in its next turn. So the first try after a close
    // can come too early.
    private func firstStepWhenHavenIsFree(of pairing: LinkPairing) throws -> Int32? {
        let deadline = Date.now.addingTimeInterval(3)
        while Date.now < deadline {
            if let descriptor = try firstStep(of: pairing) {
                return descriptor
            }
            usleep(50_000)
        }
        return nil
    }

    @Test func aMacPairsWithTheCodeOfSixNumbers() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let pairing = try test.startPairing()
        let code = try #require(pairing.macCode)
        let key = NoisePrivateKey()

        let ofTheMac = try invitation(from: pairing, code: code)
        let waiting = test.pairing(with: ofTheMac, key: key, name: "MacBook of Tim", kind: .mac)
        let change = try #require(try test.pairingChange(.waitsForConfirmation))
        let beforeTheConfirmation = try waiting.value(seconds: 0.3)
        let done = try #require(try test.confirm(true))
        let mac = try #require(try waiting.value())

        let stored = try #require(test.haven.storedState())
        #expect(CodePairing.isCode(code))
        #expect(ofTheMac.haven == pairing.invitation.haven)
        #expect(ofTheMac.key == pairing.invitation.key)
        #expect(ofTheMac.addresses == pairing.invitation.addresses)
        #expect(ofTheMac.port == pairing.invitation.port)
        #expect(ofTheMac.code != pairing.invitation.code)
        #expect(ofTheMac.showsCheckNumber == true)
        #expect(change.deviceName == "MacBook of Tim")
        #expect(change.deviceKind == .mac)
        #expect(change.checkNumber != nil)
        #expect(beforeTheConfirmation == nil)
        #expect(mac.haven == stored.haven)
        #expect(stored.devices.map(\.id) == [done.device])
        #expect(stored.devices.map(\.kind) == [.mac])
        #expect(stored.devices.map(\.publicKey) == [key.publicKey])
    }

    // The search of Portal with Bonjour in memory. The Haven of a test listens on this Mac
    // itself and Bonjour gives a home address. So the connection goes to this Mac, with the
    // port that the search found.
    private func search(for pairing: LinkPairing, in directory: MemoryDirectory) throws -> CodePairingSearch {
        let onThisMac = try #require(pairing.invitation.addresses.first?.address)
        return CodePairingSearch(type: Self.serviceType, directory: directory, timeAfterARefusal: .milliseconds(100)) { haven, code in
            try CodePairingRoute.invitation(address: onThisMac, port: haven.port, code: code)
        }
    }

    private static let serviceType = "_haven-pair-test._tcp"

    @Test func aMacFindsTheHavenAndPairsWithTheCodeOfSixNumbers() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let pairing = try test.startPairing()
        let code = try #require(pairing.macCode)
        let key = NoisePrivateKey()
        let directory = MemoryDirectory()
        let announcer = PairingAnnouncer(type: Self.serviceType, directory: directory) { _ in }
        announcer.announce(port: pairing.invitation.port)

        let ofTheMac = try search(for: pairing, in: directory).invitation(code: code)
        let waiting = test.pairing(with: ofTheMac, key: key, name: "MacBook", kind: .mac)
        _ = try #require(try test.pairingChange(.waitsForConfirmation))
        let done = try #require(try test.confirm(true))
        let mac = try #require(try waiting.value())
        announcer.announce(port: nil)

        let stored = try #require(test.haven.storedState())
        #expect(ofTheMac.haven == pairing.invitation.haven)
        #expect(ofTheMac.port == pairing.invitation.port)
        #expect(mac.haven == stored.haven)
        #expect(stored.devices.map(\.id) == [done.device])
        #expect(stored.devices.map(\.kind) == [.mac])
        #expect(stored.devices.map(\.publicKey) == [key.publicKey])
        #expect(directory.registered.isEmpty)
    }

    @Test func aMacWithAWrongCodeFindsTheHavenAndGetsNoInvitation() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let pairing = try test.startPairing()
        let code = try #require(pairing.macCode)
        let directory = MemoryDirectory()
        let announcer = PairingAnnouncer(type: Self.serviceType, directory: directory) { _ in }
        announcer.announce(port: pairing.invitation.port)
        let search = try search(for: pairing, in: directory)

        #expect(throws: CodePairingSearchError.wrongCode(guesses: 1)) {
            _ = try search.invitation(code: wrongCode(for: pairing))
        }
        let withTheCode = try search.invitation(code: code)

        #expect(withTheCode.haven == pairing.invitation.haven)
    }

    // "Add a device" is closed, so no service shows. Portal must not wait longer than its time.
    @Test func aMacFindsNoHavenWithoutAService() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let pairing = try test.startPairing()
        let code = try #require(pairing.macCode)
        let onThisMac = try #require(pairing.invitation.addresses.first?.address)
        let search = CodePairingSearch(type: Self.serviceType, directory: MemoryDirectory(), searchTime: .milliseconds(300)) { haven, code in
            try CodePairingRoute.invitation(address: onThisMac, port: haven.port, code: code)
        }

        #expect(throws: CodePairingSearchError.noHaven) {
            _ = try search.invitation(code: code)
        }
    }

    @Test func aPairedMacConnectsAgainWithoutACode() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let pairing = try test.startPairing()
        let code = try #require(pairing.macCode)
        let key = NoisePrivateKey()
        let ofTheMac = try invitation(from: pairing, code: code)
        let waiting = test.pairing(with: ofTheMac, key: key, name: "MacBook", kind: .mac)
        _ = try #require(try test.pairingChange(.waitsForConfirmation))
        _ = try #require(try test.confirm(true))
        _ = try #require(try waiting.value())

        let again = try TestClient(route: DeviceRoute(invitation: ofTheMac, key: key), name: "MacBook")

        #expect(again.haven == test.haven.storedState()?.haven)
    }

    @Test func fiveWrongCodesOfAMacStopTheCode() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let pairing = try test.startPairing()
        let code = try #require(pairing.macCode)

        for _ in 0..<Pairing.mostWrongTries {
            #expect(throws: CodePairingRouteError.wrongCode) {
                _ = try invitation(from: pairing, code: wrongCode(for: pairing))
            }
        }
        let stopped = try test.pairingChange(.stopped)

        #expect(stopped != nil)
        #expect(throws: CodePairingRouteError.notAccepted) {
            _ = try invitation(from: pairing, code: code)
        }
        #expect(throws: DeviceRouteError.notAccepted) {
            _ = try TestClient(pairingWith: pairing.invitation, key: NoisePrivateKey(), name: "iPhone")
        }
        #expect(test.daemon.isRunning)
    }

    @Test func withoutACodeAtTheMacAMacGetsNoAnswer() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let pairing = try test.startPairing()
        let code = try #require(pairing.macCode)
        let request = test.app.nextRequest()
        try test.app.send(.cancelPairing(CancelPairing(request: request)))
        _ = try #require(try test.app.done(request))

        #expect(throws: CodePairingRouteError.notAccepted) {
            _ = try invitation(from: pairing, code: code)
        }
    }

    @Test func theCodeOfSixNumbersIsForOneMac() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let pairing = try test.startPairing()
        let code = try #require(pairing.macCode)

        _ = try invitation(from: pairing, code: code)

        #expect(throws: CodePairingRouteError.notAccepted) {
            _ = try invitation(from: pairing, code: code)
        }
    }

    @Test func thePairingCodeOfAnExchangeIsForOneMac() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let pairing = try test.startPairing()
        let code = try #require(pairing.macCode)
        let ofTheMac = try invitation(from: pairing, code: code)
        let waiting = test.pairing(with: ofTheMac, name: "first", kind: .mac)
        _ = try #require(try test.pairingChange(.waitsForConfirmation))

        #expect(throws: DeviceRouteError.notAccepted) {
            _ = try TestClient(pairingWith: ofTheMac, key: NoisePrivateKey(), name: "second", kind: .mac)
        }
        _ = try #require(try test.confirm(true))
        _ = try #require(try waiting.value())
        #expect(test.haven.storedState()?.devices.map(\.name) == ["first"])
    }

    @Test func havenDoesOneExchangeAtATime() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let pairing = try test.startPairing()
        let code = try #require(pairing.macCode)
        let first = try #require(try firstStep(of: pairing))

        let second = try firstStep(of: pairing)
        Descriptor.close(first)
        let afterTheFirstLeft = try firstStepWhenHavenIsFree(of: pairing)
        afterTheFirstLeft.map(Descriptor.close)

        #expect(second == nil)
        #expect(afterTheFirstLeft != nil)
        #expect(code == pairing.macCode)
    }

    @Test func anExchangeThatStopsHalfwayIsNoWrongTry() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let pairing = try test.startPairing()
        let code = try #require(pairing.macCode)

        // Each try that comes too early counts against the address of this test. So the test
        // gives the daemon time to see each close.
        for _ in 0..<Pairing.mostWrongTries {
            let descriptor = try #require(try firstStepWhenHavenIsFree(of: pairing))
            Descriptor.close(descriptor)
            usleep(100_000)
        }
        let deadline = Date.now.addingTimeInterval(3)
        var ofTheMac: PairingInvitation?
        while ofTheMac == nil, Date.now < deadline {
            ofTheMac = try? invitation(from: pairing, code: code)
            usleep(100_000)
        }
        let stopped = try test.app.wait(seconds: 0.5) { message -> PairingChange? in
            guard case .pairingChanged(let change) = message, change.state == .stopped else {
                return nil
            }
            return change
        }

        #expect(ofTheMac?.haven == pairing.invitation.haven)
        #expect(stopped == nil)
    }

    // The Mac closes its connection after the exchange. That close must not count against its
    // address, or a person who pairs some Macs must wait.
    @Test func manyExchangesWithTheCodeDoNotBlockTheAddress() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }

        for _ in 0..<TryLimiter.mostFailures + 2 {
            let pairing = try test.startPairing()
            let code = try #require(pairing.macCode)
            _ = try invitation(from: pairing, code: code)
        }
        let pairing = try test.startPairing()
        let code = try #require(pairing.macCode)

        #expect(try invitation(from: pairing, code: code).haven == pairing.invitation.haven)
    }

    // Haven reads the length before a message first. It must not wait for a message that is
    // longer than the second message of a Mac.
    @Test func aSecondMessageOfAWrongLengthClosesTheConnectionAtOnce() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let pairing = try test.startPairing()
        let descriptor = try #require(try firstStep(of: pairing))
        defer { Descriptor.close(descriptor) }
        var buffer = [UInt8](repeating: 0, count: 64)

        try Descriptor.writeAll(descriptor, Array(try NoiseFrame.frame([UInt8](repeating: 7, count: 500)).prefix(NoiseFrame.lengthBytes)))
        let closedInTime = Descriptor.waitUntilReadable(descriptor, milliseconds: 3000)
        let answer = closedInTime ? Descriptor.read(descriptor, into: &buffer) : .wouldBlock

        #expect(closedInTime)
        #expect(answer == .closed || answer == .failed(ECONNRESET))
        #expect(test.daemon.isRunning)
    }
}
