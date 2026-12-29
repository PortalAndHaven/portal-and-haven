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

    @Test(arguments: [HavenVariant.release, HavenVariant.dev])
    func theLinkForAnUpdateSurvivesTheWayToPortal(variant: HavenVariant) {
        let url = PortalLink.checkForUpdates.url(variant: variant)

        #expect(url.absoluteString == "\(variant.portalLinkScheme)://check-for-updates")
        #expect(PortalLink(url, variant: variant) == .checkForUpdates)
    }

    @Test(arguments: [HavenVariant.release, HavenVariant.dev])
    func theLinkOfTheDemoSurvivesTheWayToPortal(variant: HavenVariant) {
        let url = PortalLink.demo.url(variant: variant)

        #expect(url.absoluteString == "\(variant.portalLinkScheme)://demo")
        #expect(PortalLink(url, variant: variant) == .demo)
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
        "portal://check-for-updates/abcdefgh",
        "portal://demo/abcdefgh",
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
