import Foundation
import Testing
@testable import HavenCore

struct PortalLinkTests {
    private static let id = SessionID("abcdefgh")!

    @Test func theLinkOfASessionHasTheFormOfItsPairOfApps() {
        let link = PortalLink.session(Self.id)

        #expect(link.url(variant: .release).absoluteString == "portal://session/abcdefgh")
        #expect(link.url(variant: .dev).absoluteString == "portal-dev://session/abcdefgh")
    }

    @Test(arguments: [HavenVariant.release, HavenVariant.dev])
    func aLinkSurvivesTheWayToPortal(variant: HavenVariant) {
        let url = PortalLink.session(Self.id).url(variant: variant)

        #expect(PortalLink(url, variant: variant) == .session(Self.id))
    }

    @Test func aLinkOfTheOtherPairOfAppsIsNoLink() throws {
        let url = PortalLink.session(Self.id).url(variant: .dev)

        #expect(PortalLink(url, variant: .release) == nil)
    }

    @Test(arguments: [
        "portal://session",
        "portal://session/",
        "portal://session/abc",
        "portal://session/abcdefgh/more",
        "portal://project/abcdefgh",
        "https://session/abcdefgh",
    ])
    func aLinkWithoutOneSessionIdIsNoLink(text: String) throws {
        let url = try #require(URL(string: text))

        #expect(PortalLink(url, variant: .release) == nil)
    }

    @Test func theProbeHasTheFormOfItsPairOfApps() {
        #expect(PortalLink.probe(variant: .release).scheme == "portal")
        #expect(PortalLink.probe(variant: .dev).scheme == "portal-dev")
    }
}
