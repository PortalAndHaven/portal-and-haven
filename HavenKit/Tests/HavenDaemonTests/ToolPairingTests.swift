import Foundation
import HavenTestSupport
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenWire

// The haven tool starts a pairing, and the user confirms the device in the Haven app.
struct ToolPairingTests {
    private func app(_ haven: TestHaven, showsPairings: Bool = true) throws -> DaemonConnection {
        try DaemonConnection.open(
            socket: haven.paths.daemonSocket,
            hello: LinkHello(client: .havenApp, name: "Haven app", followsSettings: true, showsPairings: showsPairings ? true : nil)
        )
    }

    private func pairing(_ tool: TestClient) throws -> LinkPairing? {
        let request = tool.nextRequest()
        try tool.send(.startPairing(StartPairing(request: request)))
        return try tool.wait { message -> LinkPairing? in
            guard case .pairing(let pairing) = message, pairing.request == request else {
                return nil
            }
            return pairing
        }
    }

    @Test func thePairingOfTheToolBelongsToTheHavenApp() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon(forDevices: true)
        defer { haven.stop(daemon) }
        let app = try app(haven)
        let tool = try haven.client("haven", app: .tool)

        let given = try #require(try pairing(tool))
        let shown = try app.waitFor(timeout: 5000) { message -> LinkPairing? in
            guard case .pairingStarted(let pairing) = message else {
                return nil
            }
            return pairing
        }
        #expect(shown == given)
        let confirm = tool.nextRequest()
        try tool.send(.confirmPairing(ConfirmPairing(request: confirm, accepted: true)))
        #expect(try tool.failure(confirm)?.reason == "No device is waiting to be confirmed.")

        // The end of the tool does not end the pairing. The app confirms the device.
        Thread.detachNewThread {
            _ = try? DaemonConnection.pair(with: given.invitation, key: .init(), name: "iPhone", device: .iPhone, timeout: 10_000)
        }
        _ = try app.waitFor(timeout: 10_000) { message -> Bool? in
            guard case .pairingChanged(let change) = message else {
                return nil
            }
            return change.state == .waitsForConfirmation ? true : nil
        }
        let second = tool.nextRequest()
        try tool.send(.startPairing(StartPairing(request: second)))
        #expect(try tool.failure(second)?.reason == "A device is already waiting to be confirmed in the Haven app on this Mac.")
        try app.send(.confirmPairing(ConfirmPairing(request: 7, accepted: true)))
        let id = try app.waitFor(timeout: 5000) { message -> UUID? in
            guard case .done(let done) = message, done.request == 7 else {
                return nil
            }
            return done.device
        }
        #expect(haven.storedState()?.devices.map(\.id) == [id])
    }

    @Test func aPairingThatIsOpenStaysForAnAITool() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon(forDevices: true)
        defer { haven.stop(daemon) }
        let app = try app(haven)
        let tool = try haven.client("haven", app: .tool)
        try app.send(.startPairing(StartPairing(request: 1)))
        let ofTheUser = try app.waitFor(timeout: 5000) { message -> LinkPairing? in
            guard case .pairing(let pairing) = message else {
                return nil
            }
            return pairing
        }

        let refused = tool.nextRequest()
        try tool.send(.startPairing(StartPairing(request: refused, keepsAnOpenPairing: true)))
        let reason = try tool.failure(refused)?.reason
        // The code of the user still works.
        Thread.detachNewThread {
            _ = try? DaemonConnection.pair(with: ofTheUser.invitation, key: .init(), name: "iPhone", device: .iPhone, timeout: 10_000)
        }
        let waits = try app.waitFor(timeout: 10_000) { message -> Bool? in
            guard case .pairingChanged(let change) = message else {
                return nil
            }
            return change.state == .waitsForConfirmation
        }
        try app.send(.cancelPairing(CancelPairing(request: 2)))
        _ = try app.waitFor(timeout: 5000) { message -> Bool? in
            guard case .done(let done) = message, done.request == 2 else {
                return nil
            }
            return true
        }
        let opened = tool.nextRequest()
        try tool.send(.startPairing(StartPairing(request: opened, keepsAnOpenPairing: true)))
        let shown = try app.waitFor(timeout: 5000) { message -> LinkPairing? in
            guard case .pairingStarted(let pairing) = message else {
                return nil
            }
            return pairing
        }

        #expect(reason == PairingError.aPairingIsOpen.description)
        #expect(waits)
        #expect(shown.invitation != ofTheUser.invitation)
    }

    @Test func withoutAnAppThatShowsThePairingTheToolGetsTheReason() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon(forDevices: true)
        defer { haven.stop(daemon) }
        let olderApp = try app(haven, showsPairings: false)
        let tool = try haven.client("haven", app: .tool)

        let request = tool.nextRequest()
        try tool.send(.startPairing(StartPairing(request: request)))

        #expect(try tool.failure(request)?.reason == "To add a device, open the Haven app on this Mac first. You confirm the device there.")
        #expect(olderApp.haven.id == tool.haven.id)
    }

    @Test func theHavenAppHearsOfAChangeOfADifferentClientOnly() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let app = try app(haven)
        try app.send(.watch)
        let tool = try haven.client("haven", app: .tool)

        try app.send(.changeSettings(ChangeSettings(request: 1, settings: SentSettings(keepsMacAwake: false))))
        let request = tool.nextRequest()
        try tool.send(.changeSettings(ChangeSettings(request: request, settings: SentSettings(mcpAccess: .onlyLook))))
        #expect(try tool.done(request) != nil)

        let first = try app.waitFor(timeout: 5000) { message -> HavenSettings? in
            guard case .settingsChanged(let settings) = message else {
                return nil
            }
            return settings
        }
        #expect(first == HavenSettings(awakeTime: .never, mcpAccess: .onlyLook))
        #expect(haven.storedState()?.settings.mcpAccess == .onlyLook)
    }

    // An AI tool with a terminal can run the haven tool.
    @Test(arguments: [ClientApp.tool, .portal])
    func onlyTheHavenAppGivesTheAIToolsMoreAccess(client: ClientApp) throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let app = try app(haven)
        let other = try haven.client("other", app: client)

        let more = other.nextRequest()
        try other.send(.changeSettings(ChangeSettings(request: more, settings: SentSettings(keepsMacAwake: false, mcpAccess: .lookChangeAndRemove))))
        let refusal = try other.failure(more)
        let afterTheRefusal = haven.storedState()?.settings
        try app.send(.changeSettings(ChangeSettings(request: 1, settings: SentSettings(mcpAccess: .lookChangeAndRemove))))
        _ = try app.waitFor(timeout: 5000) { message -> Bool? in
            guard case .done(let done) = message, done.request == 1 else {
                return nil
            }
            return true
        }
        let less = other.nextRequest()
        try other.send(.changeSettings(ChangeSettings(request: less, settings: SentSettings(mcpAccess: .lookAndChange))))
        let changed = try other.done(less)

        #expect(refusal?.reason == SettingsError.onlyTheAppGivesMoreAccess.description)
        #expect(afterTheRefusal?.mcpAccess ?? .lookAndChange == .lookAndChange)
        #expect(afterTheRefusal?.awakeTime != .never)
        #expect(changed != nil)
        #expect(haven.storedState()?.settings.mcpAccess == .lookAndChange)
    }
}
