import Foundation
import Testing
@testable import HavenCore
@testable import HavenLink
@testable import HavenNoise
@testable import HavenWire

struct PairingLinkTests {
    private func invitation(name: String = "MacBook of Tim & Co", code: [UInt8] = SecureLink.newCode()) -> PairingInvitation {
        PairingInvitation(
            haven: HavenInfo(id: UUID(), name: name),
            key: NoisePrivateKey().publicKey,
            addresses: [
                HavenAddress(kind: .homeNetwork, address: NetworkAddress("192.168.1.20")!),
                HavenAddress(kind: .vpn, address: NetworkAddress("100.64.0.10")!),
            ],
            port: 42836,
            code: Data(code).base64EncodedString()
        )
    }

    @Test func anInvitationSurvivesTheQRCode() throws {
        let invitation = invitation()

        let link = invitation.link(variant: .release)
        let again = try #require(PairingInvitation(link: link, variant: .release))

        #expect(again == invitation)
        #expect(link.scheme == "portal")
        #expect(link.host() == "pair")
    }

    @Test func theNameInALinkIsOneShortLine() throws {
        let link = invitation(name: "your Mac?\nTap Pair below.\u{202E}" + String(repeating: "x", count: 500)).link(variant: .release)

        let again = try #require(PairingInvitation(link: link, variant: .release))

        #expect(again.haven.name.hasPrefix("your Mac? Tap Pair below.x"))
        #expect(again.haven.name.count <= HavenInfo.longestName)
    }

    @Test func theQRCodeTellsIfHavenShowsTheCheckNumber() throws {
        var withTheNumber = invitation()
        withTheNumber.showsCheckNumber = true

        let link = withTheNumber.link(variant: .release)
        let ofAnOlderHaven = invitation().link(variant: .release)

        #expect(PairingInvitation(link: link, variant: .release) == withTheNumber)
        #expect(PairingInvitation(link: ofAnOlderHaven, variant: .release)?.showsCheckNumber == nil)
    }

    @Test func theQRCodeTellsIfHavenTakesACommitment() throws {
        var withACommitment = invitation()
        withACommitment.showsCheckNumber = true
        withACommitment.takesCommitment = true

        let link = withACommitment.link(variant: .release)
        let ofAnOlderHaven = invitation().link(variant: .release)

        #expect(PairingInvitation(link: link, variant: .release) == withACommitment)
        #expect(PairingInvitation(link: ofAnOlderHaven, variant: .release)?.takesCommitment == nil)
    }

    @Test func aKeyAndACodeWithEachKindOfCharacterSurviveTheLink() throws {
        for _ in 0..<50 {
            let invitation = invitation()

            let link = invitation.link(variant: .dev)

            #expect(PairingInvitation(link: link, variant: .dev) == invitation)
            #expect(link.query()?.contains("+") == false)
            #expect(link.query()?.contains("=192") == true)
            #expect(link.query()?.contains("%2F") == false)
        }
    }

    @Test func theLinkOfHavenDevDoesNotOpenTheInstalledPortal() {
        let link = invitation().link(variant: .dev)

        #expect(link.scheme == "portal-dev")
        #expect(PairingInvitation(link: link, variant: .release) == nil)
    }

    @Test func aLinkToASessionIsNoInvitation() throws {
        let link = try #require(URL(string: "portal://session/abcdefgh"))

        #expect(PairingInvitation(link: link, variant: .release) == nil)
    }

    @Test(arguments: ["v", "haven", "name", "key", "code", "port", "home"])
    func aLinkWithoutOneOfItsPartsIsNoInvitation(_ part: String) throws {
        var invitation = invitation()
        invitation.addresses.removeLast()
        var parts = try #require(URLComponents(url: invitation.link(variant: .release), resolvingAgainstBaseURL: false))
        parts.queryItems?.removeAll { $0.name == part }

        #expect(PairingInvitation(link: try #require(parts.url), variant: .release) == nil)
    }

    // A link can come from a web page. Haven listens only on a private address.
    @Test func aLinkGivesOnlyThePrivateAddresses() throws {
        var invitation = invitation()
        let onTheInternet = HavenAddress(kind: .homeNetwork, address: NetworkAddress("8.8.8.8")!)
        let private_ = invitation.addresses

        invitation.addresses = [onTheInternet] + private_
        #expect(PairingInvitation(link: invitation.link(variant: .release), variant: .release)?.addresses == private_)
        invitation.addresses = [onTheInternet]
        #expect(PairingInvitation(link: invitation.link(variant: .release), variant: .release) == nil)
    }

    @Test func aLinkWithACodeOfTheWrongLengthIsNoInvitation() {
        let link = invitation(code: [1, 2, 3]).link(variant: .release)

        #expect(PairingInvitation(link: link, variant: .release) == nil)
    }

    @Test func aLinkOfADifferentFormVersionIsNoInvitation() throws {
        var parts = try #require(URLComponents(url: invitation().link(variant: .release), resolvingAgainstBaseURL: false))
        parts.queryItems = parts.queryItems?.map { $0.name == "v" ? URLQueryItem(name: "v", value: "2") : $0 }

        #expect(PairingInvitation(link: try #require(parts.url), variant: .release) == nil)
    }
}
