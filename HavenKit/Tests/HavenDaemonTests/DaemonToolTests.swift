import Darwin
import Foundation
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenDaemon

struct DaemonToolTests {
    @Test func theDaemonTakesASessionOfADifferentLauncherAndItsStopLeavesTheSessionAlive() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer {
            if daemon.isRunning {
                kill(daemon.processIdentifier, SIGKILL)
            }
        }
        let id = try haven.launchKeeper(in: haven.userHome)

        let tookTheSession = try haven.wait { haven.storedState()?.sessions.map(\.id) == [id] }
        daemon.terminate()
        let stopped = try haven.wait { !daemon.isRunning }

        let state = try #require(haven.storedState())
        #expect(tookTheSession)
        try #require(stopped)
        #expect(daemon.terminationReason == .exit)
        #expect(daemon.terminationStatus == 0)
        #expect(SessionDirectory(paths: haven.paths).sessions().map(\.id) == [id])
        #expect(state.sessions.map(\.id) == [id])
        #expect(state.haven.name == Host.current().localizedName)
        #expect(state.homeFolderProject.folder == HavenState.clean(FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)))
    }
}
