import Foundation
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenLink
import HavenNoise

struct PairedHavenTests {
    private func settings() -> UserDefaults {
        let name = "paired-haven-tests-\(UUID().uuidString)"
        let settings = UserDefaults(suiteName: name)!
        settings.removePersistentDomain(forName: name)
        return settings
    }

    // The JSON that Portal for the iPhone wrote before the list moved to the shared code.
    @Test func theListOfAnEarlierBuildStaysReadable() throws {
        let settings = settings()
        let earlier = """
        [{"id":"1A38C8AB-9FED-4293-AD03-CDAE2D1F1E66","name":"Mac mini","addresses":[{"kind":"home_network","address":"192.168.1.30"},{"kind":"vpn","address":"100.64.0.12"}],"port":42837,"lastSeen":787000000,"device":"0A9C2C36-1C3B-4D29-9C37-2E7B9F1B6C10","replacedDevices":["5E0B1B4A-9F4B-4E1C-8D0B-3E0C2B7A1F11"],"macKind":"desktop"},{"id":"2B48D9BC-0AEE-4304-BE14-DEBF2E2F2F77","name":"MacBook Pro","addresses":[{"kind":"home_network","address":"192.168.1.20"}],"port":42838}]
        """
        settings.set(Data(earlier.utf8), forKey: "pairedHavens")

        let havens = PairedHavenStore(settings: settings).load()

        #expect(havens.map(\.name) == ["Mac mini", "MacBook Pro"])
        #expect(havens.first?.addresses.map(\.kind) == [.homeNetwork, .vpn])
        #expect(havens.first?.port == 42837)
        #expect(havens.first?.macKind == .desktop)
        #expect(havens.first?.replacedDevices?.count == 1)
        #expect(havens.last?.device == nil)
        #expect(havens.last?.lastSeen == nil)
    }

    @Test func aSavedListComesBackTheSame() {
        let settings = settings()
        var haven = PairedHaven(id: UUID(), name: "MacBook Pro", addresses: [HavenAddress(kind: .homeNetwork, address: NetworkAddress("192.168.1.20")!)], port: 42837)
        haven.lastSeen = Date(timeIntervalSince1970: 1_800_000_000)
        haven.device = UUID()
        haven.macKind = .laptop
        haven.localName = "MacBook-Pro.local"

        PairedHavenStore(settings: settings).save([haven])

        let json = settings.data(forKey: "pairedHavens-2").map { String(decoding: $0, as: UTF8.self) } ?? ""

        #expect(PairedHavenStore(settings: settings).load() == [haven])
        #expect(json.contains(#""address":"192.168.1.20""#))
        #expect(json.contains(#""kind":"home_network""#))
    }

    @Test func theListOfAnOlderPortalMovesOneTime() throws {
        let settings = settings()
        let first = PairedHaven(id: UUID(), name: "Mac mini", addresses: [], port: 42837)
        let later = PairedHaven(id: UUID(), name: "MacBook Pro", addresses: [], port: 42837)
        settings.set(try JSONEncoder().encode([first]), forKey: "pairedHavens")

        #expect(PairedHavenStore(settings: settings).load() == [first])
        #expect(settings.data(forKey: "pairedHavens") == nil)

        settings.set(try JSONEncoder().encode([later]), forKey: "pairedHavens")
        #expect(PairedHavenStore(settings: settings).load() == [first])
    }

    @Test func aListThatCannotBeReadIsEmpty() {
        let settings = settings()
        settings.set(Data("not json".utf8), forKey: "pairedHavens")

        #expect(PairedHavenStore(settings: settings).load().isEmpty)
    }

    @Test func theHavenOfAnotherPersonKeepsOnlyAddressesThatItCanHave() {
        let sent = ["8.8.8.8"] + (1...30).map { "192.168.1.\($0)" }
        var haven = PairedHaven(id: UUID(), name: "MacBook Pro", addresses: sent.map { HavenAddress(kind: .homeNetwork, address: NetworkAddress($0)!) }, port: 42837)

        haven.becomesTheHavenOfAnotherPerson()

        #expect(haven.isOfAnotherPerson)
        #expect(haven.addresses.map(\.address.description) == (1...16).map { "192.168.1.\($0)" })
    }

    @Test func theRouteKnowsWhoseHavenItLeadsTo() {
        var haven = PairedHaven(id: UUID(), name: "MacBook Pro", addresses: [], port: 42837)
        let keys = (device: NoisePrivateKey(), haven: NoisePrivateKey().publicKey)

        let ofTheUser = haven.route(device: keys.device, haven: keys.haven)
        haven.becomesTheHavenOfAnotherPerson()
        let ofAnotherPerson = haven.route(device: keys.device, haven: keys.haven)

        #expect(!ofTheUser.isOfAnotherPerson)
        #expect(ofAnotherPerson.isOfAnotherPerson)
        #expect(!ofAnotherPerson.canLead(to: NetworkAddress("8.8.8.8")!))
        #expect(ofAnotherPerson.canLead(to: NetworkAddress("192.168.1.20")!))
    }

    @Test func threeWrongCodesStopThePairing() {
        var tries = CodeTries()

        tries.wrongCode(guesses: 1)
        tries.wrongCode(guesses: 0)
        let afterTwo = tries.isStopped
        let leftAfterTwo = tries.left
        tries.wrongCode(guesses: 1)

        #expect(!afterTwo)
        #expect(leftAfterTwo == 1)
        #expect(tries.isStopped)
    }

    @Test func aSearchThatGaveThreeGuessesStopsThePairing() {
        var tries = CodeTries()

        tries.wrongCode(guesses: 3)

        #expect(tries.isStopped)
        #expect(tries.left == 0)
    }

    private func id(_ text: String) -> SessionID {
        SessionID(text)!
    }

    @Test func aStepGoesFromTheLastRowOfAHavenToTheFirstRowOfTheNext() {
        let rows = SidebarRows([(haven: "mac-mini", sessions: [id("aaaaaaaa"), id("bbbbbbbb")]), (haven: "macbook", sessions: [id("cccccccc")])])

        let next = rows.row(.next, from: .init(haven: "mac-mini", session: id("bbbbbbbb")))
        let back = rows.row(.previous, from: .init(haven: "macbook", session: id("cccccccc")))
        let around = rows.row(.next, from: .init(haven: "macbook", session: id("cccccccc")))

        #expect(next == .init(haven: "macbook", session: id("cccccccc")))
        #expect(back == .init(haven: "mac-mini", session: id("bbbbbbbb")))
        #expect(around == .init(haven: "mac-mini", session: id("aaaaaaaa")))
    }

    @Test func aHavenWithNoRowsIsLeftOut() {
        let rows = SidebarRows([(haven: "mac-mini", sessions: [id("aaaaaaaa")]), (haven: "offline", sessions: []), (haven: "macbook", sessions: [id("cccccccc")])])

        #expect(rows.row(.next, from: .init(haven: "mac-mini", session: id("aaaaaaaa"))) == .init(haven: "macbook", session: id("cccccccc")))
        #expect(rows.row(.previous, from: nil) == .init(haven: "macbook", session: id("cccccccc")))
    }

    @Test func noRowsGiveNoStep() {
        let rows = SidebarRows<String>([])

        #expect(rows.row(.next, from: nil) == nil)
    }
}
