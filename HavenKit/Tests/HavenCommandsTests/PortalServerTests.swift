import Foundation
import HavenTestSupport
import Synchronization
import Testing
@testable import HavenClient
@testable import HavenCommands
@testable import HavenCore
@testable import HavenLink
@testable import HavenMCP
@testable import HavenWire

// Portal on a Mac with one Haven, which is paired with a Haven on a different Mac. The other Haven
// is a second daemon on this Mac.
private final class TwoHavens {
    let here: ToolHaven
    let there: ToolHaven
    let server: PortalServer
    let changes: Changes

    final class Changes: Sendable {
        let all = Mutex<[SentPortalSettings]>([])
        let isLocked = Mutex(false)
    }

    static let reasonOfTheLock = "Portal is locked."
    static let id = UUID()
    static let offline = UUID()
    static let settings = PortalSettings(
        newSession: nil,
        newSessionChoices: ["Terminal", "Claude Code"],
        notifiesWhenASessionNeedsInput: true,
        notifiesWhenASessionIsDone: false,
        namesTheHaven: false,
        locksPortal: true,
        sendsCrashReports: false,
        textSize: 13.5
    )

    init() throws {
        here = try ToolHaven()
        there = try ToolHaven()
        let changes = Changes()
        self.changes = changes
        let route = HavenRoute.local(there.paths.daemonSocket)
        let gone = HavenRoute.device(DeviceRoute(addresses: [NetworkAddress](), port: 1, haven: .init([UInt8](repeating: 9, count: 32))!, key: .init()))
        server = PortalServer(paths: here.paths, check: ClientCheck(team: nil), answers: .init(
            havens: {
                guard !changes.isLocked.withLock({ $0 }) else {
                    throw HavenRequestError.failed(Self.reasonOfTheLock)
                }
                return [
                    .init(haven: LinkedHaven(id: Self.id, name: "Mac mini", isConnected: true), route: route),
                    .init(haven: LinkedHaven(id: Self.offline, name: "Studio", isConnected: false), route: gone),
                ]
            },
            settings: { Self.settings },
            change: { sent in
                if sent.locksPortal != nil {
                    throw HavenRequestError.failed("macOS didn't confirm that it's you.")
                }
                changes.all.withLock { $0.append(sent) }
            }
        ))
        try server.start()
    }

    func cleanUp() {
        server.stop()
        here.cleanUp()
        there.cleanUp()
    }
}

// The server of Portal needs the threads of the async code while a test waits for the haven tool. So
// each test waits on a thread of its own. A machine with a few cores has only a few of the others.
struct PortalServerTests {
    @Test func theToolUsesAHavenOnADifferentMac() async throws {
        try await onAThread {
            let havens = try TwoHavens()
            defer { havens.cleanUp() }
            let here = havens.here
            #expect(try havens.there.run("project", "add", havens.there.shop, "--name", "Shop").code == 0)

            let started = try here.run("start", "--detached", "--haven", "mac mini", "--project", "Shop", "--name", "far", "--", "echo far-$((40+2))")
            #expect(started.code == 0, "\(started.errors)")
            #expect(try here.run("wait", "far", "--haven", "Mac mini", "--timeout", "20").code == 0)

            #expect(try here.run("read", "far", "--haven", "Mac mini").output.contains("far-42"))
            #expect(try here.run("send", "far", "echo sent-$((1+1))", "--haven", "Mac mini").code == 0)
            #expect(try havens.there.waitForText("sent-2", in: "far"))
            #expect(try here.run("list", "--haven", "Mac mini").output.contains("Shop"))
            #expect(try here.run("list").output.hasPrefix("No sessions run."))
            #expect(try here.run("end", "far", "--haven", "Mac mini").code == 0)
            #expect(havens.there.wait { SessionDirectory(paths: havens.there.paths).sessions().isEmpty })
        }
    }

    @Test func theListOfHavensHasEachOne() async throws {
        try await onAThread {
            let havens = try TwoHavens()
            defer { havens.cleanUp() }
            try havens.here.run("settings", "name", "MacBook")

            let list = try havens.here.json(havens.here.run("havens", "--json")).array

            #expect(list?.map { $0["name"]?.text } == ["MacBook", "Mac mini", "Studio"])
            #expect(list?.map { $0["isThisMac"] } == [true, false, false])
            #expect(list?.map { $0["isConnected"] } == [true, true, false])
            #expect(try havens.here.run("projects", "--haven", "macbook").code == 0)
        }
    }

    @Test func aHavenThatCannotBeReachedGivesTheReason() async throws {
        try await onAThread {
            let havens = try TwoHavens()
            defer { havens.cleanUp() }

            #expect(try havens.here.run("list", "--haven", "Studio").errors == "haven: Portal can't reach this Haven right now.\n")
            #expect(try havens.here.run("list", "--haven", "Nothing").errors == "haven: There is no Haven with the id or the name Nothing. Run `haven havens` to see them.\n")
            havens.server.stop()
            #expect(try havens.here.run("list", "--haven", "Mac mini").errors == "haven: Portal isn't open on this Mac. Open Portal and try again.\n")
        }
    }

    @Test func aLockedPortalReachesNoOtherMac() async throws {
        try await onAThread {
            let havens = try TwoHavens()
            defer { havens.cleanUp() }
            try havens.here.run("settings", "name", "MacBook")
            havens.changes.isLocked.withLock { $0 = true }

            let list = try havens.here.run("havens")

            #expect(try havens.here.run("list", "--haven", "Mac mini").errors == "haven: \(TwoHavens.reasonOfTheLock)\n")
            #expect(list.output.contains("MacBook"))
            #expect(!list.output.contains("Mac mini"))
            #expect(list.errors.contains(TwoHavens.reasonOfTheLock))
            #expect(throws: ConnectionError.refused(TwoHavens.reasonOfTheLock)) { try PortalSocket.open(TwoHavens.id, at: havens.here.paths.portalSocket) }
            #expect(try havens.here.run("list").code == 0)
        }
    }

    @Test func theLockEndsTheOpenConnectionsToOtherMacs() async throws {
        try await onAThread {
            let havens = try TwoHavens()
            defer { havens.cleanUp() }
            let open = try PortalSocket.open(TwoHavens.id, at: havens.here.paths.portalSocket)
            defer { Descriptor.close(open) }
            #expect(!Descriptor.waitUntilReadable(open, milliseconds: 200))

            havens.server.closeOpenHavens()

            #expect(Descriptor.waitUntilReadable(open, milliseconds: 5000))
            var bytes = [UInt8](repeating: 0, count: 16)
            #expect(read(open, &bytes, bytes.count) == 0)
            #expect(try havens.here.run("list", "--haven", "Mac mini").code == 0)
        }
    }

    // Each Mac has its own setting for the AI tools. The stricter one of the two counts.
    @Test func anAgentGetsNoMoreOnADifferentMacThanThatMacAllows() async throws {
        try await onAThread {
            let havens = try TwoHavens()
            defer { havens.cleanUp() }
            _ = try havens.there.startTerminal("far")
            #expect(try havens.there.run("send", "far", "echo far-$((40+2))").code == 0)
            #expect(try havens.there.waitForText("far-42", in: "far"))
            let server = try ToolServer(havens.here)
            defer { _ = server.close() }

            try havens.there.run("settings", "mcp-access", "only-look")
            #expect(try server.value("read_session", ["haven": "Mac mini", "session": "far"])["text"]?.text?.contains("far-42") == true)
            #expect(try server.error("start_session", ["haven": "Mac mini", "command": "ls"])?.hasPrefix("This is about Mac mini. You can only look.") == true)
            #expect(try server.value("start_session", ["command": "ls"])["id"] != nil)

            try havens.there.run("settings", "mcp-access", "off")
            #expect(try server.error("list_sessions", ["haven": "Mac mini"])?.hasPrefix("This is about Mac mini. The user turned off") == true)

            try havens.there.chooseInTheApp(.lookChangeAndRemove)
            #expect(try server.error("end_session", ["haven": "Mac mini", "session": "far"])?.hasPrefix("You can look and change") == true)
        }
    }

    @Test func anAgentUsesAHavenOnADifferentMac() async throws {
        try await onAThread {
            let havens = try TwoHavens()
            defer { havens.cleanUp() }
            let server = try ToolServer(havens.here)
            defer { _ = server.close() }

            #expect(try server.value("list_havens")["items"]?.array?.count == 3)
            let started = try server.value("start_session", ["haven": "Mac mini", "command": "echo far-$((40+2))", "name": "far"])
            _ = try server.value("wait_for_session", ["haven": "Mac mini", "session": "far", "seconds": 20])

            #expect(started["project"] == "Home folder")
            #expect(try server.value("read_session", ["haven": "Mac mini", "session": "far"])["text"]?.text?.contains("far-42") == true)
            #expect(try server.error("change_setting", ["haven": "Mac mini", "name": "vpn", "value": "on"]) == "The setting vpn can only be changed on the Mac of that Haven.")
            #expect(try server.value("change_setting", ["haven": "Mac mini", "name": "keep-mac-awake", "value": "off"])["done"] != nil)
        }
    }

    @Test func theSettingsOfPortalShowAndChange() async throws {
        try await onAThread {
            let havens = try TwoHavens()
            defer { havens.cleanUp() }
            let here = havens.here

            let list = try here.json(here.run("settings", "--json")).array ?? []
            let values = Dictionary(uniqueKeysWithValues: list.map { ($0["name"]?.text ?? "", $0["value"]?.text ?? "") })
            #expect(values["portal-new-session"] == "Ask every time")
            #expect(values["portal-notify-needs-input"] == "on")
            #expect(values["portal-notify-done"] == "off")
            #expect(values["portal-lock"] == "on")
            #expect(values["portal-text-size"] == "13.5")
            #expect(list.first { $0["name"] == "portal-new-session" }?["options"] == ["Ask every time", "Terminal", "Claude Code"])

            #expect(try here.run("settings", "portal-text-size", "15").code == 0)
            #expect(try here.run("settings", "portal-notify-done", "on").code == 0)
            #expect(try here.run("settings", "portal-text-size", "100").errors == "haven: The setting portal-text-size takes a number from 6 to 48.\n")
            #expect(try here.run("settings", "portal-lock", "off").errors == "haven: macOS didn't confirm that it's you.\n")
            #expect(havens.changes.all.withLock { $0 } == [SentPortalSettings(textSize: 15), SentPortalSettings(notifiesWhenASessionIsDone: true)])
        }
    }

    @Test func aProgramOfADifferentTeamIsRefused() async throws {
        try await onAThread {
            let haven = try ToolHaven(startsTheDaemon: false)
            defer { haven.cleanUp() }
            let server = PortalServer(paths: haven.paths, check: ClientCheck(team: "AAAAAAAAAA"), answers: .init(havens: { [] }, settings: { TwoHavens.settings }, change: { _ in }))
            try server.start()
            defer { server.stop() }

            #expect(throws: ConnectionError.refused("Haven only accepts apps from its own developer.")) { try PortalSocket.havens(at: haven.paths.portalSocket) }
        }
    }
}
