import Foundation
import Testing
@testable import HavenCore
@testable import HavenLink
@testable import HavenNoise
@testable import HavenWire

struct LinkFrameTests {
    private static let id = SessionID("abcdefgh")!
    private static let project = Project(id: UUID(), name: "Shop", folder: "/Users/someone/shop")

    private static let session = SessionSummary(
        id: id,
        project: project.id,
        program: .claudeCode,
        command: ["/bin/zsh", "-l", "-i", "-c", "claude"],
        folder: "/Users/someone/shop",
        name: "Fix the login",
        earlierNames: ["Claude Code"],
        programCanChangeTheName: false,
        startedAt: Date(timeIntervalSince1970: 1_800_000_000),
        endedAt: Date(timeIntervalSince1970: 1_800_000_600),
        exitCode: 0,
        closedAt: Date(timeIntervalSince1970: 1_800_000_700),
        windows: nil
    )

    private static let messages: [LinkMessage] = [
        .hello(LinkHello(client: .portal, name: "Portal on this Mac")),
        .watch,
        .addProject(AddProject(request: 1, name: "Shop", folder: "/Users/someone/shop")),
        .renameProject(RenameProject(request: 2, project: project.id, name: "Webshop")),
        .removeProject(RemoveProject(request: 3, project: project.id)),
        .startSession(StartSession(request: 4, project: project.id, program: .terminal, size: TerminalSize(columns: 120, rows: 40, cellWidth: 8, cellHeight: 17))),
        .endSession(EndSession(request: 5, session: id)),
        .renameSession(RenameSession(request: 6, session: id, name: "Release notes")),
        .allowNameChange(AllowNameChange(request: 7, session: id, allowed: true)),
        .memoryRequest(MemoryRequest(request: 8)),
        .openSession(OpenSession(session: id)),
        .appearanceRequest(AppearanceRequest(request: 9)),
        .folderRequest(FolderRequest(request: 10, path: "/Users/someone/Development")),
        .folderRequest(FolderRequest(request: 11)),
        .closeSession(CloseSession(request: 12, session: id)),
        .programCheck(ProgramCheck(request: 13, session: id)),
        .renameHaven(RenameHaven(request: 14, name: "Mac in the office")),
        .settingsRequest(SettingsRequest(request: 15)),
        .changeSettings(ChangeSettings(request: 16, settings: HavenSettings(keepsMacAwake: false))),
        .accessRequest(AccessRequest(request: 17)),
        .welcome(LinkWelcome(haven: HavenInfo(id: UUID(), name: "MacBook"))),
        .refused(LinkRefusal(reason: "Haven only accepts apps from its own developer.")),
        .state(LinkState(projects: [project], sessions: [session])),
        .projectChanged(project),
        .sessionChanged(session),
        .removed(LinkRemoval(projects: [project.id], sessions: [id])),
        .done(LinkDone(request: 4, session: id)),
        .failed(LinkFailure(request: 3, reason: "The Home folder project can't be removed.")),
        .memory(LinkMemory(request: 8, sessions: [SessionMemory(session: id, bytes: 123_456_789)])),
        .sessionOpened,
        .appearance(LinkAppearance(request: 9, lines: ["font-family = Inconsolata", "palette = 0=#24292e"])),
        .folders(LinkFolders(request: 10, path: "/Users/someone/Development", home: "/Users/someone", folders: ["acme", "northwind"])),
        .programChecked(LinkProgramCheck(request: 13, programRuns: true)),
        .havenChanged(HavenInfo(id: UUID(), name: "Mac in the office")),
        .settings(LinkSettings(request: 15, settings: HavenSettings(keepsMacAwake: true))),
        .access(LinkAccess(request: 17, canOpenAllFiles: false)),
        .hello(LinkHello(client: .portal, name: "iPhone", device: .iPhone)),
        .changeSettings(ChangeSettings(request: 18, settings: HavenSettings(keepsMacAwake: true, listensOnHomeNetwork: true, listensOnVPN: true))),
        .startPairing(StartPairing(request: 19)),
        .confirmPairing(ConfirmPairing(request: 20, accepted: true)),
        .cancelPairing(CancelPairing(request: 21)),
        .removeDevice(RemoveDevice(request: 22, device: device.id)),
        .welcome(LinkWelcome(haven: HavenInfo(id: UUID(), name: "MacBook"), addresses: addresses, port: 42836, macKind: .laptop)),
        .state(LinkState(projects: [project], sessions: [session], devices: [device])),
        .removed(LinkRemoval(devices: [device.id])),
        .done(LinkDone(request: 20, device: device.id)),
        .pairing(LinkPairing(
            request: 19,
            invitation: PairingInvitation(
                haven: HavenInfo(id: UUID(), name: "MacBook"),
                key: NoisePrivateKey().publicKey,
                addresses: addresses,
                port: 42836,
                code: Data(SecureLink.newCode()).base64EncodedString()
            ),
            expiresAt: Date(timeIntervalSince1970: 1_800_000_300)
        )),
        .pairingChanged(PairingChange(state: .waitsForDevice)),
        .pairingChanged(PairingChange(state: .waitsForConfirmation, deviceName: "iPhone", deviceKind: .iPhone)),
        .pairingChanged(PairingChange(state: .stopped)),
        .deviceChanged(device),
        .checkNetworks(CheckNetworks(request: 23)),
        .networksChanged(networks),
        .networksChanged([]),
        .state(LinkState(projects: [project], sessions: [], devices: [], networks: networks)),
        .changeLocalPortal(ChangeLocalPortal(request: 24, isBlocked: true)),
        .localPortalChanged(LocalPortal(isConnected: true)),
        .localPortalChanged(LocalPortal(isBlocked: true)),
        .state(LinkState(projects: [project], sessions: [], localPortal: LocalPortal(isConnected: true))),
    ]

    private static let networks = [
        HavenNetwork(kind: .homeNetwork, address: NetworkAddress("192.168.1.20")!, interface: "en0", isListening: true),
        HavenNetwork(kind: .vpn, address: NetworkAddress("100.64.0.10")!, interface: "utun4", isListening: false),
    ]

    private static let device = Device(id: UUID(), name: "iPad", kind: .iPad, isConnected: false, lastSeen: Date(timeIntervalSince1970: 1_800_000_000))

    private static let addresses = [
        HavenAddress(kind: .homeNetwork, address: NetworkAddress("192.168.1.20")!),
        HavenAddress(kind: .vpn, address: NetworkAddress("100.64.0.10")!),
    ]

    @Test(arguments: messages)
    func aMessageSurvivesTheSocket(message: LinkMessage) throws {
        var decoder = LinkDecoder()

        decoder.append(LinkFrame.encode(message))

        #expect(try decoder.next() == message)
        #expect(try decoder.next() == nil)
    }

    @Test func messagesArriveInOrderWhenTheBytesComeInSmallPieces() throws {
        let bytes = Self.messages.flatMap(LinkFrame.encode)
        var decoder = LinkDecoder()
        var received: [LinkMessage] = []

        for byte in bytes {
            decoder.append([byte])
            while let message = try decoder.next() {
                received.append(message)
            }
        }

        #expect(received == Self.messages)
    }

    @Test func aKeeperMessageIsAnErrorOnTheSocketOfTheDaemon() {
        var decoder = LinkDecoder()
        decoder.append(WireFrame.encode(.hello(Hello(kind: .control))))

        #expect(throws: WireError.unknownType(1)) {
            _ = try decoder.next()
        }
    }

    @Test func aMessageOfTheDaemonIsAnErrorForAKeeperClient() {
        var decoder = WireDecoder()
        decoder.append(LinkFrame.encode(.sessionOpened))

        #expect(throws: WireError.unknownType(201)) {
            _ = try decoder.next()
        }
    }

    @Test func theBytesAfterOpenSessionStayForTheKeeper() throws {
        let keeperBytes = WireFrame.encode(.hello(Hello(kind: .terminal, size: TerminalSize(columns: 80, rows: 24))))
        var decoder = LinkDecoder()
        decoder.append(LinkFrame.encode(.openSession(OpenSession(session: Self.id))) + keeperBytes.prefix(3))

        let first = try decoder.next()
        let rest = decoder.takeRest()

        #expect(first == .openSession(OpenSession(session: Self.id)))
        #expect(rest == Array(keeperBytes.prefix(3)))
        #expect(decoder.takeRest().isEmpty)
    }

    @Test func badJSONIsAnError() {
        var decoder = LinkDecoder()
        decoder.append([130, 2, 0, 0, 0] + Array("{]".utf8))

        #expect(throws: WireError.badPayload(130)) {
            _ = try decoder.next()
        }
    }

    @Test func theNamesInTheJSONAreStable() throws {
        let frame = LinkFrame.encode(.startSession(StartSession(request: 4, project: Self.project.id, program: .claudeCode, size: TerminalSize(columns: 80, rows: 24))))

        let json = String(decoding: frame.dropFirst(WireFrame.headerLength), as: UTF8.self)

        #expect(frame.first == 133)
        #expect(json == "{\"program\":\"claude_code\",\"project\":\"\(Self.project.id.uuidString)\",\"request\":4,\"size\":{\"cellHeight\":0,\"cellWidth\":0,\"columns\":80,\"rows\":24}}")
    }
}
