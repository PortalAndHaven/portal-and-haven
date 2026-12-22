import Testing
@testable import HavenCore

struct HavenVariantTests {
    @Test(arguments: [
        "nl.roodfruit.haven",
        "nl.roodfruit.haven.daemon",
        "nl.roodfruit.haven.keeper",
        "nl.roodfruit.haven.cli",
        "nl.roodfruit.portal",
    ])
    func theIdsOfTheInstalledAppsGiveTheReleaseVariant(bundleIdentifier: String) {
        #expect(HavenVariant.variant(for: bundleIdentifier) == .release)
    }

    @Test(arguments: [
        "nl.roodfruit.haven.dev",
        "nl.roodfruit.haven.dev.daemon",
        "nl.roodfruit.haven.dev.keeper",
        "nl.roodfruit.haven.dev.cli",
        "nl.roodfruit.portaldev",
    ])
    func theIdsOfTheDevAppsGiveTheDevVariant(bundleIdentifier: String) {
        #expect(HavenVariant.variant(for: bundleIdentifier) == .dev)
    }

    @Test(arguments: [nil, "com.apple.dt.xctest.tool", "nl.roodfruit.havenly", "nl.roodfruit.nexus"])
    func aProgramWithoutOneOfOurIdsIsADevProgram(bundleIdentifier: String?) {
        #expect(HavenVariant.variant(for: bundleIdentifier) == .dev)
    }

    @Test func theInstalledAppsKeepTheirNames() {
        let release = HavenVariant.release

        #expect(release.havenName == "Haven")
        #expect(release.portalName == "Portal")
        #expect(release.havenBundleIdentifier == "nl.roodfruit.haven")
        #expect(release.portalBundleIdentifier == "nl.roodfruit.portal")
        #expect(release.homeFolderName == ".haven")
        #expect(release.supportFolderName == "Haven")
        #expect(release.portalLinkScheme == "portal")
        #expect(release.filesFolderName == "haven-files")
    }

    @Test func theDevAppsHaveNamesOfTheirOwn() {
        let dev = HavenVariant.dev

        #expect(dev.havenName == "Haven Dev")
        #expect(dev.portalName == "Portal Dev")
        #expect(dev.havenBundleIdentifier == "nl.roodfruit.haven.dev")
        #expect(dev.portalBundleIdentifier == "nl.roodfruit.portaldev")
        #expect(dev.homeFolderName == ".haven-dev")
        #expect(dev.supportFolderName == "Haven Dev")
        #expect(dev.portalLinkScheme == "portal-dev")
        #expect(dev.filesFolderName == "haven-dev-files")
    }
}
