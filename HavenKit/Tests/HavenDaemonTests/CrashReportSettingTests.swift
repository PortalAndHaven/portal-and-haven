import Foundation
import Testing
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenNoise
@testable import HavenWire

// The switch "Send crash reports" of the Haven app, as the daemon keeps it, and the names that a
// crash report of the daemon must not hold.
struct CrashReportSettingTests {
    private func change(_ settings: SentSettings, with client: TestClient) throws {
        let request = client.nextRequest()
        try client.send(.changeSettings(ChangeSettings(request: request, settings: settings)))
        _ = try #require(try client.done(request))
    }

    @Test func aNewHavenSendsCrashReports() {
        #expect(HavenState(havenName: "Test Mac", homeFolder: "/Users/someone").settings.sendsCrashReports)
    }

    @Test func aStateFileOfBeforeTheCrashReportsHasTheSwitchOn() throws {
        let stored = try JSONEncoder().encode(HavenState(havenName: "Test Mac", homeFolder: "/Users/someone"))
        var fields = try #require(try JSONSerialization.jsonObject(with: stored) as? [String: Any])
        var settings = try #require(fields["settings"] as? [String: Any])
        settings["sendsCrashReports"] = nil
        fields["settings"] = settings
        let withoutTheSwitch = try JSONSerialization.data(withJSONObject: fields)

        let state = try JSONDecoder().decode(HavenState.self, from: withoutTheSwitch)

        #expect(state.settings.sendsCrashReports)
    }

    @Test func theHavenAppTurnsTheCrashReportsOfTheDaemonOffAndOn() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let app = try haven.client("Haven", app: .havenApp)

        try change(SentSettings(sendsCrashReports: false), with: app)
        let off = haven.storedState()?.settings
        try change(SentSettings(sendsCrashReports: true), with: app)
        let on = haven.storedState()?.settings

        #expect(off == HavenSettings(sendsCrashReports: false))
        #expect(on == HavenSettings(sendsCrashReports: true))
    }

    @Test func aClientOfBeforeTheCrashReportsDoesNotTurnThemOnAgain() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let app = try haven.client("Haven", app: .havenApp)
        try change(SentSettings(sendsCrashReports: false), with: app)

        try change(SentSettings(keepsMacAwake: false, listensOnHomeNetwork: false, listensOnVPN: false, sendsNotifications: true), with: app)

        #expect(haven.storedState()?.settings == HavenSettings(keepsMacAwake: false, sendsCrashReports: false))
    }

    @Test func aDeviceCannotTurnOffTheCrashReportsOfHaven() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let paired = try test.pair()

        try change(SentSettings(keepsMacAwake: false, sendsCrashReports: false), with: paired.client)

        #expect(test.haven.storedState()?.settings == HavenSettings(keepsMacAwake: false, sendsCrashReports: true))
    }

    @Test func theNamesOfTheStateAreTheNamesThatAReportMustNotHold() throws {
        var state = HavenState(havenName: "Mac mini of Jo", homeFolder: "/Users/someone")
        let project = try state.addProject(name: "Acme Booking API", folder: "/Users/someone/Development/acme-booking", folderExists: { _ in true })
        let group = try state.addGroup(to: project.id, name: "PR Reviews")
        var session = StoredSession(id: .random(), project: project.id, program: .terminal, command: [], folder: "/Users/someone/work", startedAt: .now)
        session.rename(to: "TT-412 payment retry")
        session.rename(to: "TT-412 second name")
        state.sessions = [session]
        _ = state.addDevice(name: "iPhone of Jo", kind: .iPhone, publicKey: NoisePrivateKey().publicKey, at: .now)

        let names = state.privateNames

        #expect(names.isSuperset(of: [
            "Mac mini of Jo", "Acme Booking API", project.folder, "acme-booking",
            group.name, "TT-412 payment retry", "TT-412 second name", "/Users/someone/work", "iPhone of Jo",
            "Home folder", "/Users/someone", "someone",
        ]))
    }
}
