import Foundation
import Testing
@testable import HavenCore
@testable import HavenLink
@testable import HavenNoise
@testable import HavenWire

// The messages of release 0.3.0 for the haven tool. A session of this release keeps its keeper
// through later updates, so the bytes of its messages must stay.
struct ToolMessageTests {
    private static let settings = PortalSettings(
        newSession: "Claude Code",
        newSessionChoices: ["Terminal", "Claude Code"],
        notifiesWhenASessionNeedsInput: true,
        notifiesWhenASessionIsDone: false,
        namesTheHaven: false,
        locksPortal: true,
        sendsCrashReports: false,
        textSize: 13.5
    )

    private static let keeperMessages: [(message: WireMessage, type: UInt8, content: String)] = [
        (.textRequest(TextRequest(lines: 100)), 13, #"{"lines":100}"#),
        (.typing(Typing(text: "ls", keys: [KeyPress(.enter), KeyPress("ctrl+c")!])), 14, #"{"keys":["enter","ctrl+c"],"text":"ls"}"#),
        (.typing(Typing()), 14, #"{"keys":[]}"#),
        (.sessionText(SessionText(text: "a\nb", hasEarlierLines: true, isOnlyTheWindow: false, commandRuns: true)), 71, #"{"commandRuns":true,"hasEarlierLines":true,"isOnlyTheWindow":false,"text":"a\nb"}"#),
        (.sessionText(SessionText(text: "", hasEarlierLines: false, isOnlyTheWindow: true)), 71, #"{"hasEarlierLines":false,"isOnlyTheWindow":true,"text":""}"#),
        (.typed, 72, ""),
    ]

    @Test(arguments: keeperMessages.indices)
    func aMessageOfTheKeeperHasTheseBytes(index: Int) throws {
        let (message, type, content) = Self.keeperMessages[index]
        var decoder = WireDecoder()

        decoder.append(WireFrame.encode(message))

        #expect(WireFrame.encode(message) == WireFrame.frame(type: type, Array(content.utf8)))
        #expect(try decoder.next() == message)
    }

    private static let id = UUID(uuidString: "0E984725-C51C-4BF4-9960-E1C80E27ABA0")!

    private static let linkMessages: [LinkMessage] = [
        .havensRequest(HavensRequest(request: 1)),
        .havens(LinkHavens(request: 1, havens: [LinkedHaven(id: id, name: "Mac mini", isConnected: true)])),
        .openHaven(OpenHaven(haven: id)),
        .havenOpened,
        .portalSettingsRequest(PortalSettingsRequest(request: 2)),
        .portalSettings(LinkPortalSettings(request: 2, settings: settings)),
        .changePortalSettings(ChangePortalSettings(request: 3, settings: SentPortalSettings(newSession: "Terminal", textSize: 14))),
        .settingsChanged(HavenSettings(mcpAccess: .lookChangeAndRemove)),
        .hello(LinkHello(client: .havenApp, name: "Haven", followsSettings: true, showsPairings: true)),
    ]

    @Test(arguments: linkMessages)
    func aMessageOfTheDaemonOrOfPortalSurvivesTheSocket(message: LinkMessage) throws {
        var decoder = LinkDecoder()

        decoder.append(LinkFrame.encode(message))

        #expect(try decoder.next() == message)
    }

    @Test func aWelcomeOfAnOlderKeeperDoesNotSayThatItGivesText() throws {
        let info = SessionInfo(
            id: SessionID("abcdefgh")!, name: nil, command: [], workingDirectory: "/tmp", keeperProcess: 1, programProcess: 2,
            startedAt: Date(timeIntervalSince1970: 1_800_000_000), size: TerminalSize(columns: 80, rows: 24), terminalClients: 0, title: nil
        )
        let older = String(decoding: WireFrame.encode(.welcome(Welcome(session: info))), as: UTF8.self)
        var decoder = WireDecoder()
        decoder.append(WireFrame.encode(.welcome(Welcome(session: info, givesTextAndTypes: true))))

        #expect(!older.contains("givesTextAndTypes"))
        #expect(try decoder.next() == .welcome(Welcome(session: info, givesTextAndTypes: true)))
    }

    @Test func aStateOfBeforeTheMCPServerHasTheStandardAccessAndAnUnknownOneCanOnlyLook() throws {
        let decoder = JSONDecoder()

        #expect(try decoder.decode(HavenSettings.self, from: Data(#"{"keepsMacAwake":true}"#.utf8)).mcpAccess == .lookAndChange)
        #expect(try decoder.decode(HavenSettings.self, from: Data(#"{"keepsMacAwake":true,"mcpAccess":"everything"}"#.utf8)).mcpAccess == .onlyLook)
        #expect(MCPAccess.allCases.sorted() == [.off, .onlyLook, .lookAndChange, .lookChangeAndRemove])
    }
}
