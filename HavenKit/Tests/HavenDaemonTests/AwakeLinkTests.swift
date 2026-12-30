import Foundation
import HavenTestSupport
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenWire

// The real daemon with a sample Mac. A daemon with a home of a test never changes the lid of the real
// Mac.
struct AwakeLinkTests {
    private func write(_ power: MacPower, to file: URL) throws {
        try JSONEncoder().encode(power).write(to: file, options: .atomic)
    }

    private func awake(of client: TestClient, from start: Int = 0, that fits: (AwakeState) -> Bool) throws -> AwakeState? {
        try client.wait(from: start) { message -> AwakeState? in
            switch message {
            case .state(let state): state.awake.flatMap { fits($0) ? $0 : nil }
            case .awakeChanged(let state): fits(state) ? state : nil
            default: nil
            }
        }
    }

    @Test func aClosedMacWithALowBatteryWarnsTheDevicesAndPortalOnADifferentMac() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let file = haven.paths.home.appending(path: "power.json")
        try FileManager.default.createDirectory(at: haven.paths.home, withIntermediateDirectories: true)
        try write(MacPower(hasLid: true, isOnCharger: false, battery: 80), to: file)
        try haven.pairADevice()
        let daemon = try haven.startDaemon(power: file)
        defer { haven.stop(daemon) }
        let app = try haven.client("Haven", app: .havenApp, writesNotes: true, followsAwake: true)
        let portal = try haven.client("Portal", followsAwake: true)
        let olderPortal = try haven.client("Portal of before the lid")
        for client in [app, portal, olderPortal] {
            try client.send(.watch)
        }
        let clean = try #require(try app.noteRequest(.keepOnly))
        try app.send(.noteAnswer(NoteAnswer(request: clean.request, result: .deleted)))
        let request = app.nextRequest()
        try app.send(.changeSettings(ChangeSettings(request: request, settings: HavenSettings(awakeTime: .always, awakeWithLidClosed: true))))
        _ = try #require(try app.done(request))
        #expect(try awake(of: app) { $0.hasLid } == AwakeState(hasLid: true))

        try write(MacPower(hasLid: true, lidIsClosed: true, isOnCharger: false, battery: 80), to: file)
        usleep(1_500_000)
        try write(MacPower(hasLid: true, lidIsClosed: true, isOnCharger: false, battery: 19), to: file)

        let warning = try #require(try app.noteRequest(.write)?.warning)
        let sleeping = try awake(of: portal) { $0.goesToSleep }
        #expect(warning.limit == .batteryLow)
        #expect(warning.haven.id == app.haven.id)
        #expect(sleeping == AwakeState(hasLid: true, limit: .batteryLow, goesToSleep: true))

        let before = portal.received.count
        try write(MacPower(hasLid: true, isOnCharger: true, battery: 19), to: file)
        #expect(try awake(of: portal, from: before) { !$0.goesToSleep } == AwakeState(hasLid: true))
        #expect(!olderPortal.received.contains { if case .awakeChanged = $0 { true } else { false } })
    }

    @Test func aMacWithNoLidTellsThat() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let file = haven.paths.home.appending(path: "power.json")
        try FileManager.default.createDirectory(at: haven.paths.home, withIntermediateDirectories: true)
        try write(MacPower(), to: file)
        let daemon = try haven.startDaemon(power: file)
        defer { haven.stop(daemon) }
        let app = try haven.client("Haven", app: .havenApp, followsAwake: true)
        try app.send(.watch)

        #expect(try awake(of: app) { _ in true } == AwakeState(hasLid: false))
    }
}
