import Foundation
import HavenTestSupport
import Synchronization
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenLink
@testable import HavenNoise
@testable import HavenWire

// The Bonjour service of "Add a device" and the search of Portal for it, with Bonjour in memory.
struct PairingServiceTests {
    private static let type = "_haven-pair-test._tcp"
    private static let home = NetworkAddress("192.168.1.20")!

    private final class States: Sendable {
        private let values = Mutex<[PairingAnnouncer.State]>([])

        func add(_ state: PairingAnnouncer.State) {
            values.withLock { $0.append(state) }
        }

        var all: [PairingAnnouncer.State] {
            values.withLock { $0 }
        }
    }

    private final class Tries: Sendable {
        private let values = Mutex<[FoundHaven]>([])

        func add(_ haven: FoundHaven) {
            values.withLock { $0.append(haven) }
        }

        var all: [FoundHaven] {
            values.withLock { $0 }
        }
    }

    private static let invitation = PairingInvitation(
        haven: HavenInfo(id: UUID(), name: "Mac mini"),
        key: NoisePrivateKey().publicKey,
        addresses: [HavenAddress(kind: .homeNetwork, address: home)],
        port: 5000,
        code: Data(repeating: 7, count: 32).base64EncodedString()
    )

    // MARK: - The service of Haven

    @Test func theServiceExistsOnlyWhileACodeWorks() {
        let directory = MemoryDirectory()
        let states = States()
        let announcer = PairingAnnouncer(type: Self.type, directory: directory) { states.add($0) }

        announcer.announce(port: 5000)
        directory.settle()
        let whileACodeWorks = directory.registered
        announcer.announce(port: nil)
        directory.settle()

        #expect(whileACodeWorks.map(\.type) == [Self.type])
        #expect(whileACodeWorks.map(\.port) == [5000])
        #expect(directory.registered.isEmpty)
        #expect(states.all == [.starting, .on, .off])
        #expect(announcer.state == .off)
    }

    @Test func theSamePortKeepsItsServiceAndANewPortGetsANewOne() {
        let directory = MemoryDirectory()
        let announcer = PairingAnnouncer(type: Self.type, directory: directory) { _ in }

        announcer.announce(port: 5000)
        directory.settle()
        let first = directory.registered
        announcer.announce(port: 5000)
        directory.settle()
        let again = directory.registered
        announcer.announce(port: 5001)
        directory.settle()

        #expect(again == first)
        #expect(directory.registered.map(\.port) == [5001])
        #expect(directory.registered.map(\.name) != first.map(\.name))
    }

    @Test func theServiceGoesAwayWithItsAnnouncer() {
        let directory = MemoryDirectory()
        var announcer: PairingAnnouncer? = PairingAnnouncer(type: Self.type, directory: directory) { _ in }
        announcer?.announce(port: 5000)
        directory.settle()

        announcer = nil

        #expect(directory.registered.isEmpty)
    }

    @Test func theAnnouncerTellsWhenMacOSRefusesTheLocalNetwork() {
        let directory = MemoryDirectory()
        directory.answerEachService(with: .notAllowed)
        let announcer = PairingAnnouncer(type: Self.type, directory: directory) { _ in }

        announcer.announce(port: 5000)
        directory.settle()
        let refused = announcer.state
        directory.answerEachService(with: .registered)
        announcer.tryAgain()
        directory.settle()

        #expect(refused == .notAllowed)
        #expect(announcer.state == .on)
        #expect(directory.registered.map(\.port) == [5000])
    }

    // The window of Haven tries again each few seconds while macOS refuses the service.
    @Test func aNewTryAfterARefusalKeepsTheStateUntilMacOSAnswers() {
        let directory = MemoryDirectory()
        directory.answerEachService(with: .notAllowed)
        let states = States()
        let announcer = PairingAnnouncer(type: Self.type, directory: directory) { states.add($0) }
        announcer.announce(port: 5000)
        directory.settle()

        announcer.tryAgain()
        let duringTheTry = announcer.state
        directory.settle()
        announcer.tryAgain()
        directory.settle()

        #expect(duringTheTry == .notAllowed)
        #expect(states.all == [.starting, .notAllowed])
        #expect(announcer.state == .notAllowed)
    }

    // The answer of macOS comes on a different thread, and it can come while the report of the
    // start is still on its way. The reports must still come in the order of the changes. Here
    // the report of the start is slow, so the answer comes during it.
    @Test func theReportOfTheStartComesBeforeTheAnswerOfMacOS() {
        let directory = MemoryDirectory()
        directory.answerEachService(with: .notAllowed)
        let states = States()
        let announcer = PairingAnnouncer(type: Self.type, directory: directory) { state in
            if state == .starting {
                Thread.sleep(forTimeInterval: 0.05)
            }
            states.add(state)
        }

        announcer.announce(port: 5000)
        directory.settle()

        #expect(states.all == [.starting, .notAllowed])
    }

    @Test func aNewTryChangesNothingForAServiceThatWorks() {
        let directory = MemoryDirectory()
        let announcer = PairingAnnouncer(type: Self.type, directory: directory) { _ in }
        announcer.announce(port: 5000)
        directory.settle()
        let first = directory.registered

        announcer.tryAgain()
        directory.settle()

        #expect(directory.registered == first)
        #expect(announcer.state == .on)
    }

    // macOS answers later. The code can stop before that answer.
    @Test func anAnswerForAServiceThatIsGoneChangesNothing() {
        let directory = MemoryDirectory()
        directory.answerEachService(with: .notAllowed)
        let announcer = PairingAnnouncer(type: Self.type, directory: directory) { _ in }

        announcer.announce(port: 5000)
        announcer.announce(port: nil)
        directory.settle()

        #expect(announcer.state == .off)
    }

    @Test func theNameOfTheServiceSaysNothingAboutTheMac() {
        let first = PairingService.newName()
        let second = PairingService.newName()

        let onlyHexDigits = first.allSatisfy { $0.isHexDigit }

        #expect(first != second)
        #expect(first.count >= 12)
        #expect(onlyHexDigits)
        #expect(PairingService.type(for: .release) == "_haven-pair._tcp")
        #expect(PairingService.type(for: .dev) == "_haven-pair-dev._tcp")
    }

    // MARK: - The search of Portal

    private func search(in directory: MemoryDirectory, seconds: Double = 5, afterARefusal: Double = 0.1, retryAfter: Double = 60, pair: @escaping @Sendable (FoundHaven, String) throws -> PairingInvitation) -> CodePairingSearch {
        CodePairingSearch(type: Self.type, directory: directory, searchTime: .seconds(seconds), timeAfterARefusal: .seconds(afterARefusal), retryWait: .seconds(retryAfter), pair: pair)
    }

    // The first connection fails while macOS shows its question about the local network.
    @Test func aHavenThatPortalCouldNotReachGetsANewTry() throws {
        let directory = MemoryDirectory()
        let atHome = FoundHaven(address: Self.home, port: 5000)
        directory.showToEachSearch([atHome], type: Self.type)
        let tries = Tries()

        let found = try search(in: directory, seconds: 3, retryAfter: 0.1) { haven, _ in
            tries.add(haven)
            guard tries.all.count > 2 else {
                throw CodePairingRouteError.notReachable
            }
            return Self.invitation
        }.invitation(code: "482936")

        #expect(found == Self.invitation)
        #expect(tries.all == [atHome, atHome, atHome])
    }

    @Test func aHavenThatStaysUnreachableEndsWithNoHavenAtTheEndOfTheSearchTime() {
        let directory = MemoryDirectory()
        directory.showToEachSearch([FoundHaven(address: Self.home, port: 5000)], type: Self.type)
        let tries = Tries()
        let clock = ContinuousClock()
        let start = clock.now

        #expect(throws: CodePairingSearchError.noHaven) {
            _ = try search(in: directory, seconds: 1, retryAfter: 0.1) { haven, _ in
                tries.add(haven)
                throw CodePairingRouteError.notReachable
            }.invitation(code: "482936")
        }

        #expect(clock.now - start < .seconds(3))
        #expect(tries.all.count >= 3)
    }

    @Test func theSearchGivesTheInvitationOfTheHavenThatHasTheCode() throws {
        let directory = MemoryDirectory(address: Self.home)
        let announcer = PairingAnnouncer(type: Self.type, directory: directory) { _ in }
        announcer.announce(port: 5000)
        let tries = Tries()

        let found = try search(in: directory) { haven, code in
            tries.add(haven)
            guard code == "482936" else {
                throw CodePairingRouteError.notAccepted
            }
            return Self.invitation
        }.invitation(code: "482936")

        #expect(found == Self.invitation)
        #expect(tries.all == [FoundHaven(address: Self.home, port: 5000)])
        #expect(directory.runningSearches == 0)
    }

    // The search time must end the search, so it must not be long. The Havens come at the start
    // of the search, so a slow machine does not end the search before they come.
    @Test func theSearchTriesOnlyAPrivateAddress() {
        let directory = MemoryDirectory()
        let tries = Tries()
        let search = search(in: directory, seconds: 1.5) { haven, _ in
            tries.add(haven)
            throw CodePairingRouteError.notReachable
        }
        let onTheInternet = FoundHaven(address: NetworkAddress("8.8.8.8")!, port: 5000)
        let onThisMac = FoundHaven(address: NetworkAddress("127.0.0.1")!, port: 5000)
        let atHome = FoundHaven(address: Self.home, port: 5000)
        directory.showToEachSearch([onTheInternet, onThisMac, atHome], type: Self.type)

        #expect(throws: CodePairingSearchError.noHaven) {
            _ = try search.invitation(code: "482936")
        }

        #expect(tries.all == [atHome])
    }

    @Test func aHavenIsTriedOneTime() {
        let directory = MemoryDirectory()
        let tries = Tries()
        let search = search(in: directory, seconds: 1.5) { haven, _ in
            tries.add(haven)
            throw CodePairingRouteError.notReachable
        }
        let atHome = FoundHaven(address: Self.home, port: 5000)
        directory.showToEachSearch([atHome, atHome], type: Self.type)

        #expect(throws: CodePairingSearchError.noHaven) {
            _ = try search.invitation(code: "482936")
        }

        #expect(tries.all == [atHome])
    }

    @Test func theSearchGoesOnAfterAHavenThatDoesNotHaveTheCode() throws {
        let directory = MemoryDirectory()
        let other = FoundHaven(address: NetworkAddress("192.168.1.30")!, port: 6000)
        let real = FoundHaven(address: Self.home, port: 5000)
        let search = search(in: directory, afterARefusal: 2) { haven, _ in
            guard haven == real else {
                throw CodePairingRouteError.notAccepted
            }
            return Self.invitation
        }

        directory.showToEachSearch([other, real], type: Self.type)

        let found = try search.invitation(code: "482936")

        #expect(found == Self.invitation)
    }

    @Test func aHavenThatRefusesTheCodeGivesAWrongCodeFast() {
        let directory = MemoryDirectory(address: Self.home)
        let announcer = PairingAnnouncer(type: Self.type, directory: directory) { _ in }
        announcer.announce(port: 5000)
        let clock = ContinuousClock()
        let start = clock.now

        #expect(throws: CodePairingSearchError.wrongCode(guesses: 1)) {
            _ = try search(in: directory, seconds: 5, afterARefusal: 0.1) { _, _ in
                throw CodePairingRouteError.wrongCode
            }.invitation(code: "000000")
        }

        #expect(clock.now - start < .seconds(2))
        #expect(directory.runningSearches == 0)
    }

    // Each of them can check one guess of the code.
    @Test func theSearchStopsAfterThreeHavensThatGotTheProof() {
        let directory = MemoryDirectory()
        let havens = (5000..<5020).map { FoundHaven(address: Self.home, port: $0) }
        directory.showToEachSearch(havens, type: Self.type)
        let tries = Tries()
        let search = search(in: directory, seconds: 3, afterARefusal: 3) { haven, _ in
            tries.add(haven)
            throw CodePairingRouteError.wrongCode
        }

        #expect(throws: CodePairingSearchError.wrongCode(guesses: 3)) {
            _ = try search.invitation(code: "482936")
        }
        #expect(tries.all.count == 3)
        #expect(throws: CodePairingSearchError.wrongCode(guesses: 1)) {
            _ = try search.invitation(code: "482936", mostGuesses: 1)
        }
        #expect(tries.all.count == 4)
    }

    // A Mac on Wi-Fi and on a cable has two addresses. One wrong code of the user is one guess.
    @Test func aMacWithMoreAddressesGetsOneProof() throws {
        let directory = MemoryDirectory()
        let addresses = ["192.168.1.20", "192.168.1.21", "10.0.0.5"].map { FoundHaven(address: NetworkAddress($0)!, port: 5000) }
        directory.showToEachSearch(addresses, type: Self.type, service: "one Mac")
        let tries = Tries()
        let wrong = search(in: directory, seconds: 3, afterARefusal: 0.5) { haven, _ in
            tries.add(haven)
            throw CodePairingRouteError.wrongCode
        }

        #expect(throws: CodePairingSearchError.wrongCode(guesses: 1)) {
            _ = try wrong.invitation(code: "482936")
        }
        #expect(tries.all == [addresses[0]])
    }

    @Test func aMacGetsTheProofAtTheAddressThatWorks() {
        let directory = MemoryDirectory()
        let addresses = ["192.168.1.20", "192.168.1.21"].map { FoundHaven(address: NetworkAddress($0)!, port: 5000) }
        directory.showToEachSearch(addresses, type: Self.type, service: "one Mac")
        let tries = Tries()
        let search = search(in: directory, seconds: 3, afterARefusal: 0.5) { haven, _ in
            tries.add(haven)
            throw haven == addresses[0] ? CodePairingRouteError.notReachable : CodePairingRouteError.wrongCode
        }

        #expect(throws: CodePairingSearchError.wrongCode(guesses: 1)) {
            _ = try search.invitation(code: "482936")
        }
        #expect(tries.all == addresses)
    }

    // The proof tells the other side if its guess is right. So a connection that breaks after it is no
    // Haven that Portal could not reach.
    @Test func aConnectionThatBreaksAfterTheProofCountsAsAWrongCode() throws {
        let thisMac = NetworkAddress("127.0.0.1")!
        let listener = try TCPSocket.listen(on: thisMac, port: 0)
        defer { Descriptor.close(listener) }
        let port = try TCPSocket.port(of: listener)
        Thread.detachNewThread {
            guard Descriptor.waitUntilReadable(listener, milliseconds: 5000), let network = try? TCPSocket.accept(listener)?.descriptor else {
                return
            }
            defer { Descriptor.close(network) }
            guard let opening = Self.message(from: network), let server = try? CodePairingServer(opening: opening, code: "000000") else {
                return
            }
            try? Descriptor.writeAll(network, server.offer)
            _ = Self.message(from: network)
            var resets = linger(l_onoff: 1, l_linger: 0)
            setsockopt(network, SOL_SOCKET, SO_LINGER, &resets, socklen_t(MemoryLayout<linger>.size))
        }

        #expect(throws: CodePairingRouteError.wrongCode) {
            _ = try CodePairingRoute.invitation(address: thisMac, port: port, code: "482936")
        }
    }

    private static func message(from network: Int32) -> [UInt8]? {
        var bytes: [UInt8] = []
        while bytes.count < NoiseFrame.lengthBytes || bytes.count < NoiseFrame.lengthBytes + Int(bytes[0]) << 8 + Int(bytes[1]) {
            var buffer = [UInt8](repeating: 0, count: 256)
            guard Descriptor.waitUntilReadable(network, milliseconds: 5000), case .bytes(let count) = Descriptor.read(network, into: &buffer) else {
                return nil
            }
            bytes += buffer[..<count]
        }
        return Array(bytes.dropFirst(NoiseFrame.lengthBytes))
    }

    @Test func withNoHavenTheSearchEndsAfterItsTime() {
        let directory = MemoryDirectory()
        let clock = ContinuousClock()
        let start = clock.now

        #expect(throws: CodePairingSearchError.noHaven) {
            _ = try search(in: directory, seconds: 0.3) { _, _ in Self.invitation }.invitation(code: "482936")
        }

        #expect(clock.now - start >= .seconds(0.3))
        #expect(clock.now - start < .seconds(2))
        #expect(directory.runningSearches == 0)
    }

    @Test func theSearchTellsWhenMacOSRefusesTheLocalNetwork() {
        let directory = MemoryDirectory()
        directory.startEachSearch(with: .notAllowed)
        let clock = ContinuousClock()
        let start = clock.now

        #expect(throws: CodePairingSearchError.notAllowed) {
            _ = try search(in: directory) { _, _ in Self.invitation }.invitation(code: "482936")
        }

        #expect(clock.now - start < .seconds(2))
    }

    // The real Bonjour of this Mac. It needs the local network permission of macOS for the
    // program that runs the tests, so it runs only when a person asks for it.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HAVEN_TEST_BONJOUR"] != nil, "Set HAVEN_TEST_BONJOUR to run the test with the real Bonjour."))
    func aSearchFindsAServiceOfThisMacThroughBonjour() throws {
        let directory = BonjourDirectory()
        let answers = Mutex<[ServiceAnswer]>([])
        let found = Mutex<[FoundHaven]>([])
        let service = directory.register(type: Self.type, name: PairingService.newName(), port: 54321) { answer in
            answers.withLock { $0.append(answer) }
        }
        defer { service.cancel() }
        let search = directory.search(type: Self.type) { event in
            if case .found(let haven, _) = event {
                found.withLock { $0.append(haven) }
            }
        }
        defer { search.cancel() }

        let deadline = Date.now.addingTimeInterval(10)
        while Date.now < deadline, !found.withLock({ $0.contains { $0.port == 54321 && $0.address.isPrivate } }) {
            usleep(50_000)
        }

        #expect(answers.withLock { $0 } == [.registered])
        #expect(found.withLock { $0.contains { $0.port == 54321 && $0.address.isPrivate } })
    }
}
