import Foundation
import HavenTestSupport
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenWire

// The build that the real daemon tells, so the Haven app can see an older daemon after an update.
struct DaemonBuildTests {
    @Test func theDaemonTellsAClientOnTheMacTheBuildOfItsFile() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let inTheFile = ProgramBuild.builds(inProgramAt: URL(filePath: TestProducts.daemon))

        let app = try haven.client("Haven", app: .havenApp)

        let told = try #require(app.connection.welcome.build)
        #expect(inTheFile.contains(told))
        #expect(ProgramBuild.reasonForANewStart(buildsInTheApp: inTheFile, buildThatRuns: told) == nil)
    }

    @Test func theDaemonAndTheKeeperOfOneBuildHaveDifferentBuilds() {
        let daemon = ProgramBuild.builds(inProgramAt: URL(filePath: TestProducts.daemon))
        let keeper = ProgramBuild.builds(inProgramAt: URL(filePath: TestProducts.keeper))

        #expect(!daemon.isEmpty)
        #expect(!keeper.isEmpty)
        #expect(Set(daemon).isDisjoint(with: keeper))
    }

    // A release build can hold the program for more than one kind of processor.
    @Test func aFileForMoreThanOneProcessorHasTheBuildOfItsPart() throws {
        let combined = FileManager.default.temporaryDirectory.appending(path: "havend-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: combined) }
        let lipo = Process()
        lipo.executableURL = URL(filePath: "/usr/bin/lipo")
        lipo.arguments = ["-create", TestProducts.daemon, "-output", combined.path(percentEncoded: false)]
        try lipo.run()
        lipo.waitUntilExit()
        let start = try Data(contentsOf: combined).prefix(4)

        let builds = ProgramBuild.builds(inProgramAt: combined)

        #expect(Array(start) == [0xCA, 0xFE, 0xBA, 0xBE])
        #expect(!builds.isEmpty)
        #expect(builds == ProgramBuild.builds(inProgramAt: URL(filePath: TestProducts.daemon)))
    }

    @Test func aDeviceDoesNotGetTheBuild() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }

        let paired = try test.pair()

        #expect(paired.client.connection.welcome.build == nil)
        #expect(try TestClient(route: paired.route, name: "iPhone").connection.welcome.build == nil)
    }

    @Test func theSnapshotKeepsTheBuildOfTheHaven() {
        var snapshot = HavenSnapshot()

        snapshot.apply(.welcome(LinkWelcome(haven: HavenInfo(id: UUID(), name: "Mac"), build: "21A1CA82-0410-3D9A-B227-2E48FB108268")))
        let first = snapshot.havenBuild
        snapshot.apply(.welcome(LinkWelcome(haven: HavenInfo(id: UUID(), name: "Mac"))))

        #expect(first == "21A1CA82-0410-3D9A-B227-2E48FB108268")
        #expect(snapshot.havenBuild == nil)
    }
}
