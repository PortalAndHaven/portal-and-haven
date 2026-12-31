import Foundation
import Testing
@testable import HavenCore
@testable import HavenLink
@testable import HavenNoise
@testable import HavenWire

struct LinkFrameTests {
    private static let id = SessionID("abcdefgh")!
    private static let project = Project(id: UUID(), name: "Shop", folder: "/Users/someone/shop")
    private static let groupID = UUID()

    private static let session = SessionSummary(
        id: id,
        project: project.id,
        program: .claudeCode,
        command: ["/bin/zsh", "-l", "-i", "-c", "claude"],
        folder: "/Users/someone/shop",
        name: "Fix the login",
        nameOfTheUser: "Fix the login",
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
        .changeSettings(ChangeSettings(request: 16, settings: HavenSettings(awakeTime: .never))),
        .changeSettings(ChangeSettings(request: 16, settings: SentSettings(removesFiles: .afterOneHour))),
        .accessRequest(AccessRequest(request: 17)),
        .addGroup(AddGroup(request: 18, project: project.id, name: "PR Reviews")),
        .renameGroup(RenameGroup(request: 19, group: groupID, name: "Reviews")),
        .removeGroup(RemoveGroup(request: 20, group: groupID, endsSessions: true)),
        .moveSession(MoveSession(request: 21, session: id, project: project.id, group: groupID, before: SessionID("bcdefghj")!)),
        .startSession(StartSession(request: 22, project: project.id, program: .claudeCode, size: TerminalSize(columns: 80, rows: 24, cellWidth: 8, cellHeight: 17), group: groupID)),
        .projectChanged(Project(id: project.id, name: "Shop", folder: "/Users/someone/shop", groups: [ProjectGroup(id: groupID, name: "PR Reviews")], sessionOrder: [id])),
        .done(LinkDone(request: 18, group: groupID)),
        .addGroup(AddGroup(request: 24, project: project.id, name: "PR Reviews", before: .session(id))),
        .moveSession(MoveSession(request: 25, session: id, project: project.id, beforeGroup: groupID)),
        .moveGroup(MoveGroup(request: 26, group: groupID, before: .group(UUID()))),
        .moveGroup(MoveGroup(request: 27, group: groupID)),
        .projectChanged(Project(id: project.id, name: "Shop", folder: "/Users/someone/shop", groups: [ProjectGroup(id: groupID, name: "PR Reviews")], sessionOrder: [id], listOrder: [.session(id), .group(groupID)])),
        .welcome(LinkWelcome(haven: HavenInfo(id: UUID(), name: "MacBook"))),
        .welcome(LinkWelcome(haven: HavenInfo(id: UUID(), name: "MacBook"), colorsAndFont: .portalDark)),
        .changeColorsAndFont(ChangeColorsAndFont(request: 23, colorsAndFont: .portalLight)),
        .colorsAndFontChanged(ColorsAndFontChange(colorsAndFont: .fromHaven)),
        .hello(LinkHello(client: .portal, name: "Portal", followsTemplates: true, followsColorsAndFont: true)),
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
        .settings(LinkSettings(request: 15, settings: HavenSettings(awakeTime: .always, awakeWithLidClosed: true))),
        .access(LinkAccess(request: 17, canOpenAllFiles: false)),
        .hello(LinkHello(client: .portal, name: "iPhone", device: .iPhone)),
        .changeSettings(ChangeSettings(request: 18, settings: HavenSettings(awakeTime: .always, awakeWithLidClosed: true, listensOnHomeNetwork: true, listensOnVPN: true))),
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
            expiresAt: Date(timeIntervalSince1970: 1_800_000_300),
            macCode: "048213"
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
        .report(SessionReport(request: 25, session: id, state: .started, tool: "claude-code", conversation: "conversation-1", conversationFile: "/Users/someone/conversation-1.jsonl", at: Date(timeIntervalSince1970: 1_800_000_000.25))),
        .report(SessionReport(request: 26, session: id, state: .needsInput, text: "Run the tests?", at: Date(timeIntervalSince1970: 1_800_000_001))),
        .sessionChanged(sessionOfATool),
        .continueSession(ContinueSession(request: 27, session: id, size: TerminalSize(columns: 120, rows: 40, cellWidth: 8, cellHeight: 17))),
        .sessionChanged(sessionThatCanContinue),
        .hello(LinkHello(client: .portal, name: "iPhone", device: .iPhone, followsTemplates: true)),
        .startSession(StartSession(request: 28, project: project.id, program: .claudeCode, size: TerminalSize(columns: 60, rows: 30), text: "/ticket TT-415")),
        .saveTemplate(SaveTemplate(request: 29, template: template)),
        .removeTemplate(RemoveTemplate(request: 30, template: template.id)),
        .orderTemplates(OrderTemplates(request: 31, order: .byHand, templates: [template.id])),
        .orderTemplates(OrderTemplates(request: 32, order: .byName)),
        .orderProjects(OrderProjects(request: 40, projects: [project.id, UUID()])),
        .unwatchedWindows(UnwatchedWindows(sessions: [id], unusedFor: 121.5)),
        .unwatchedWindows(UnwatchedWindows(sessions: [], unusedFor: 0)),
        .hello(LinkHello(client: .portal, name: "iPhone", device: .iPhone, showsCheckNumber: true, checkNumberCommitment: Data(repeating: 7, count: 32))),
        .checkNumberValueOfHaven(CheckNumberValue()),
        .checkNumberValueOfPortal(CheckNumberValue()),
        .welcome(LinkWelcome(haven: HavenInfo(id: UUID(), name: "MacBook"), knowsUnwatchedWindows: true)),
        .projectOrderChanged(ProjectOrderChange(projects: [UUID(), project.id])),
        .hello(LinkHello(client: .portal, name: "Portal", followsProjectOrder: true)),
        .welcome(LinkWelcome(haven: HavenInfo(id: UUID(), name: "MacBook"), ordersProjects: true)),
        .templatesChanged(TemplateList(templates: [template], order: .byHand)),
        .templatesChanged(TemplateList()),
        .state(LinkState(projects: [project], sessions: [], templates: TemplateList(templates: [template]))),
        .hello(LinkHello(client: .havenApp, name: "Haven", followsTemplates: true, writesNotes: true)),
        .changeSettings(ChangeSettings(request: 33, settings: HavenSettings(sendsNotifications: false))),
        .noteRequest(.write(request: 1, note)),
        .noteRequest(.write(request: 2, noteWithoutAName)),
        .noteRequest(.delete(request: 3, note.id)),
        .noteRequest(.keepOnly(request: 4, [note.id, noteWithoutAName.id])),
        .noteRequest(.keepOnly(request: 5, [])),
        .noteAnswer(NoteAnswer(request: 1, result: .written)),
        .noteAnswer(NoteAnswer(request: 3, result: .deleted)),
        .noteAnswer(NoteAnswer(request: 2, result: .failed, reason: "The network is off.")),
        .noteAnswer(NoteAnswer(request: 4, result: .noAccount)),
        .welcome(LinkWelcome(haven: HavenInfo(id: UUID(), name: "MacBook"), takesFiles: true)),
        .welcome(LinkWelcome(haven: HavenInfo(id: UUID(), name: "MacBook"), givesFiles: true)),
        .readFile(ReadFile(request: 37, session: id, path: "~/My notes/plan (2).md")),
        .readFile(ReadFile(request: 38, session: id, path: "app/User.php", offset: 262_144, version: "1.2.3")),
        .readFile(ReadFile(request: 39, session: id, path: "app/User.php", onlyPath: true)),
        .filePiece(LinkFilePiece(request: 37, name: "plan (2).md", size: 4, version: "1.2.3", bytes: Data([0, 127, 128, 255]), isLast: true, path: "/Users/someone/My notes/plan (2).md")),
        .filePiece(LinkFilePiece(request: 38, name: "large.bin", size: ReadFile.largestFile, version: "1.2.3", bytes: Data(count: ReadFile.largestPiece), isLast: false)),
        .storeFile(StoreFile(request: 34, file: UUID(), name: "image.png", bytes: Data([0, 127, 128, 255]), isLast: false)),
        .storeFile(StoreFile(request: 35, file: UUID(), name: "", bytes: Data(), isLast: true, isStopped: true)),
        .storeFile(StoreFile(request: 37, file: UUID(), name: "image.png", bytes: Data([1]), isLast: true, session: id)),
        .storeFile(StoreFile(request: 36, file: UUID(), name: "large.bin", bytes: Data(count: StoreFile.largestPiece), isLast: true)),
        .done(LinkDone(request: 36, path: "/Users/someone/.haven/files/abcdefgh/large-1a2b3c4d.bin")),
    ]

    private static let note = SessionNote(
        id: UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!,
        haven: HavenInfo(id: UUID(uuidString: "0E984725-C51C-4BF4-9960-E1C80E27ABA0")!, name: "MacBook Pro"),
        session: id,
        sessionName: "TT-412 payment retry",
        project: "Acme Booking API",
        kind: .needsInput,
        time: Date(timeIntervalSince1970: 1_800_000_005)
    )

    private static let noteWithoutAName = SessionNote(
        haven: HavenInfo(id: UUID(), name: "MacBook Pro"),
        session: id,
        sessionName: nil,
        project: "Home folder",
        kind: .done,
        time: Date(timeIntervalSince1970: 1_800_000_010)
    )

    private static let template = Template(
        name: "Hotfix release",
        icon: "wrench",
        program: .claudeCode,
        text: "Hotfix TT-{1}: {2}\nDeploy to {3} after tests.",
        variables: [
            TemplateVariable(number: 1, question: "Ticket number", kind: .number),
            TemplateVariable(number: 2, question: "What is broken?", kind: .text),
            TemplateVariable(number: 3, question: "Environment", kind: .choice, choices: ["staging", "production"]),
        ],
        project: project.id
    )

    private static let sessionThatCanContinue: SessionSummary = {
        var ended = session
        ended.tool = "claude-code"
        ended.canContinue = true
        ended.continues = SessionID("hgfedcba")
        return ended
    }()

    private static let sessionOfATool = SessionSummary(
        id: id,
        project: project.id,
        program: .terminal,
        command: [],
        folder: "/Users/someone/shop",
        name: nil,
        earlierNames: [],
        programCanChangeTheName: true,
        startedAt: Date(timeIntervalSince1970: 1_800_000_000),
        endedAt: nil,
        exitCode: nil,
        windows: 1,
        tool: "claude-code",
        activity: .needsInput,
        activityText: "Run the tests?",
        filesFolder: "/Users/someone/.haven/files/abcdefgh"
    )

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

    @Test func aSessionNamesItsProgram() {
        var other = Self.session
        other.program = .other
        other.command = ["/opt/homebrew/bin/vim", "notes.txt"]

        #expect(Self.session.programName == "Claude Code")
        #expect(Self.sessionOfATool.programName == "Terminal")
        #expect(other.programName == "vim")
    }

    @Test func onlyASessionOfAnAIToolHasTheTitleOfItsProgramInANotification() {
        var ofATool = Self.sessionOfATool
        ofATool.name = "TT-12 fix the login"
        var plain = ofATool
        plain.tool = nil
        plain.name = "mysql -u root -pSECRET"
        var plainWithANameOfTheUser = plain
        plainWithANameOfTheUser.nameOfTheUser = "Database"

        #expect(ofATool.nameInANotification == "TT-12 fix the login")
        #expect(plain.nameInANotification == nil)
        #expect(plainWithANameOfTheUser.nameInANotification == "Database")
    }

    @Test func aPlainTerminalOfAHavenOfBeforeTheNameOfTheUserHasNoNameInANotification() throws {
        let json = "{\"command\":[],\"earlierNames\":[],\"folder\":\"/Users/someone/shop\",\"id\":\"abcdefgh\",\"name\":\"mysql -u root -pSECRET\",\"program\":\"terminal\",\"programCanChangeTheName\":true,\"project\":\"\(Self.project.id.uuidString)\",\"startedAt\":1800000000000,\"windows\":1}"
        var decoder = LinkDecoder()
        decoder.append(WireFrame.frame(type: 196, Array(json.utf8)))

        guard case .sessionChanged(let session) = try decoder.next() else {
            Issue.record("The message is no session.")
            return
        }

        #expect(session.name == "mysql -u root -pSECRET")
        #expect(session.nameOfTheUser == nil)
        #expect(session.nameInANotification == nil)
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

    @Test func aSessionOfAHavenOfBeforeTheReportsHasNoToolAndNoActivity() throws {
        let json = "{\"command\":[],\"earlierNames\":[],\"folder\":\"/Users/someone/shop\",\"id\":\"abcdefgh\",\"program\":\"terminal\",\"programCanChangeTheName\":true,\"project\":\"\(Self.project.id.uuidString)\",\"startedAt\":1800000000000,\"windows\":1}"
        var decoder = LinkDecoder()
        decoder.append(WireFrame.frame(type: 196, Array(json.utf8)))

        guard case .sessionChanged(let session) = try decoder.next() else {
            Issue.record("The message is no session.")
            return
        }

        #expect(session.tool == nil)
        #expect(session.activity == nil)
        #expect(session.activityText == nil)
        #expect(session.canContinue == nil)
        #expect(session.continues == nil)
    }

    @Test func theNamesOfTheOneOrderOfAProjectInTheJSONAreStable() {
        let project = Project(id: Self.project.id, name: "Shop", folder: "shop", groups: [], sessionOrder: [Self.id], listOrder: [.group(Self.groupID), .session(Self.id)])
        let frame = LinkFrame.encode(.projectChanged(project))

        let json = String(decoding: frame.dropFirst(WireFrame.headerLength), as: UTF8.self)

        #expect(frame.first == 195)
        #expect(json == "{\"folder\":\"shop\",\"groups\":[],\"id\":\"\(Self.project.id.uuidString)\",\"isHomeFolder\":false,\"listOrder\":[{\"group\":\"\(Self.groupID.uuidString)\"},{\"session\":\"abcdefgh\"}],\"name\":\"Shop\",\"sessionOrder\":[\"abcdefgh\"]}")
    }

    @Test func theNamesOfAMoveOfAGroupInTheJSONAreStable() {
        let frame = LinkFrame.encode(.moveGroup(MoveGroup(request: 30, group: Self.groupID, before: .session(Self.id))))

        let json = String(decoding: frame.dropFirst(WireFrame.headerLength), as: UTF8.self)

        #expect(frame.first == 164)
        #expect(json == "{\"before\":{\"session\":\"abcdefgh\"},\"group\":\"\(Self.groupID.uuidString)\",\"request\":30}")
    }

    @Test func theNewPartsOfAMoveOfASessionAndOfANewGroupHaveStableNames() {
        let move = LinkFrame.encode(.moveSession(MoveSession(request: 31, session: Self.id, project: Self.project.id, beforeGroup: Self.groupID)))
        let add = LinkFrame.encode(.addGroup(AddGroup(request: 32, project: Self.project.id, name: "Reviews", before: .group(Self.groupID))))

        let moveJSON = String(decoding: move.dropFirst(WireFrame.headerLength), as: UTF8.self)
        let addJSON = String(decoding: add.dropFirst(WireFrame.headerLength), as: UTF8.self)

        #expect(moveJSON == "{\"beforeGroup\":\"\(Self.groupID.uuidString)\",\"project\":\"\(Self.project.id.uuidString)\",\"request\":31,\"session\":\"abcdefgh\"}")
        #expect(addJSON == "{\"before\":{\"group\":\"\(Self.groupID.uuidString)\"},\"name\":\"Reviews\",\"project\":\"\(Self.project.id.uuidString)\",\"request\":32}")
    }

    // A Haven of before the one order must get the requests that it knows with no new part.
    @Test func aRequestWithNoPartOfTheOneOrderHasNoNameForItInTheJSON() {
        let move = LinkFrame.encode(.moveSession(MoveSession(request: 31, session: Self.id, project: Self.project.id, before: SessionID("bcdefghj"))))
        let add = LinkFrame.encode(.addGroup(AddGroup(request: 32, project: Self.project.id, name: "Reviews")))
        let project = LinkFrame.encode(.projectChanged(Self.project))

        #expect(String(decoding: move, as: UTF8.self).contains("\"before\":\"bcdefghj\""))
        #expect(!String(decoding: move, as: UTF8.self).contains("beforeGroup"))
        #expect(!String(decoding: add, as: UTF8.self).contains("before"))
        #expect(!String(decoding: project, as: UTF8.self).contains("listOrder"))
    }

    @Test func aProjectOfAHavenOfBeforeTheOneOrderHasNoSuchOrder() throws {
        let json = "{\"folder\":\"shop\",\"groups\":[],\"id\":\"\(Self.project.id.uuidString)\",\"isHomeFolder\":false,\"name\":\"Shop\",\"sessionOrder\":[\"abcdefgh\"]}"
        var decoder = LinkDecoder()
        decoder.append(WireFrame.frame(type: 195, Array(json.utf8)))

        guard case .projectChanged(let project) = try decoder.next() else {
            Issue.record("The message is no project.")
            return
        }

        #expect(project.listOrder == nil)
        #expect(project.sessionOrder == [Self.id])
    }

    @Test func aMoveOfASessionFromAPortalOfBeforeTheOneOrderHasNoGroupBeforeIt() throws {
        let json = "{\"before\":\"bcdefghj\",\"project\":\"\(Self.project.id.uuidString)\",\"request\":31,\"session\":\"abcdefgh\"}"
        var decoder = LinkDecoder()
        decoder.append(WireFrame.frame(type: 162, Array(json.utf8)))

        guard case .moveSession(let move) = try decoder.next() else {
            Issue.record("The message is no move of a session.")
            return
        }

        #expect(move.before == SessionID("bcdefghj"))
        #expect(move.beforeGroup == nil)
    }

    @Test func aSessionWithoutAToolHasNoPartForItInTheJSON() {
        let frame = LinkFrame.encode(.sessionChanged(Self.session))

        let json = String(decoding: frame.dropFirst(WireFrame.headerLength), as: UTF8.self)

        #expect(!json.contains("tool"))
        #expect(!json.contains("activity"))
        #expect(!json.contains("canContinue"))
        #expect(!json.contains("continues"))
    }

    @Test func theNamesOfTheRequestThatContinuesASessionAreStable() {
        let frame = LinkFrame.encode(.continueSession(ContinueSession(request: 27, session: Self.id, size: TerminalSize(columns: 80, rows: 24))))

        let json = String(decoding: frame.dropFirst(WireFrame.headerLength), as: UTF8.self)

        #expect(frame.first == 154)
        #expect(json == "{\"request\":27,\"session\":\"abcdefgh\",\"size\":{\"cellHeight\":0,\"cellWidth\":0,\"columns\":80,\"rows\":24}}")
    }

    @Test func aSessionThatCanContinueHasTheMarkInTheJSON() {
        let frame = LinkFrame.encode(.sessionChanged(Self.sessionThatCanContinue))

        let json = String(decoding: frame.dropFirst(WireFrame.headerLength), as: UTF8.self)

        #expect(json.contains("\"canContinue\":true"))
        #expect(json.contains("\"continues\":\"hgfedcba\""))
    }

    @Test func theNamesOfAReportInTheJSONAreStable() {
        let frame = LinkFrame.encode(.report(SessionReport(request: 26, session: Self.id, state: .needsInput, tool: "claude-code", process: 4321, text: "Run the tests?", at: Date(timeIntervalSince1970: 1_800_000_001))))

        let json = String(decoding: frame.dropFirst(WireFrame.headerLength), as: UTF8.self)

        #expect(frame.first == 153)
        #expect(json == "{\"at\":1800000001000,\"process\":4321,\"request\":26,\"session\":\"abcdefgh\",\"state\":\"needs_input\",\"text\":\"Run the tests?\",\"tool\":\"claude-code\"}")
    }

    @Test func theTextForACardIsOneLineWithoutControlCharacters() {
        #expect(SessionReport.cardText("  Run\n the\ttests?  ") == "Run the tests?")
        #expect(SessionReport.cardText("Red \u{1B}[31mtext\u{07}") == "Red [31mtext")
        #expect(SessionReport.cardText(String(repeating: "é", count: 250))?.count == 200)
        #expect(SessionReport.cardText(" \n ") == nil)
        #expect(SessionReport.cardText(nil) == nil)
    }

    @Test func theTextForACardKeepsItsDirection() {
        #expect(SessionReport.cardText("Delete \u{202E}txt.stnuocca\u{202C}?") == "Delete txt.stnuocca?")
        #expect(SessionReport.cardText("One \u{2066}two\u{2069}") == "One two")
        #expect(SessionReport.cardText("Delete \u{200F}txt.stnuocca\u{200E}\u{061C}?") == "Delete txt.stnuocca?")
    }

    @Test func aCharacterWithManyMarksDoesNotMakeTheTextForACardLong() {
        let marks = String(repeating: "\u{0301}", count: 5000)

        #expect(SessionReport.cardText("Run it? e\(marks)") == "Run it?")
        #expect(SessionReport.cardText("e\(marks)") == nil)
    }

    @Test func anExitOfAKeeperOfBeforeTheTimeOfTheRequestHasNoSuchTime() throws {
        var decoder = WireDecoder()
        decoder.append(WireFrame.frame(type: 66, Array("{\"code\":0,\"requested\":true}".utf8)))

        #expect(try decoder.next() == .programExit(ProgramExit(code: 0, signal: nil, requested: true, secondsSinceRequest: nil)))
    }

    @Test func theNamesInTheJSONAreStable() throws {
        let frame = LinkFrame.encode(.startSession(StartSession(request: 4, project: Self.project.id, program: .claudeCode, size: TerminalSize(columns: 80, rows: 24))))

        let json = String(decoding: frame.dropFirst(WireFrame.headerLength), as: UTF8.self)

        #expect(frame.first == 133)
        #expect(json == "{\"program\":\"claude_code\",\"project\":\"\(Self.project.id.uuidString)\",\"request\":4,\"size\":{\"cellHeight\":0,\"cellWidth\":0,\"columns\":80,\"rows\":24}}")
    }

    @Test func theNamesOfARequestForANoteInTheJSONAreStable() {
        let frame = LinkFrame.encode(.noteRequest(.write(request: 7, Self.note)))

        let json = String(decoding: frame.dropFirst(WireFrame.headerLength), as: UTF8.self)

        #expect(frame.first == 214)
        #expect(json == "{\"action\":\"write\",\"note\":{\"haven\":{\"id\":\"0E984725-C51C-4BF4-9960-E1C80E27ABA0\",\"name\":\"MacBook Pro\"},\"id\":\"6F9619FF-8B86-D011-B42D-00C04FC964FF\",\"kind\":\"needs_input\",\"project\":\"Acme Booking API\",\"session\":\"abcdefgh\",\"sessionName\":\"TT-412 payment retry\",\"time\":1800000005000},\"request\":7}")
    }

    @Test func theNamesOfAnAnswerAboutANoteInTheJSONAreStable() {
        let frame = LinkFrame.encode(.noteAnswer(NoteAnswer(request: 7, result: .noAccount)))

        let json = String(decoding: frame.dropFirst(WireFrame.headerLength), as: UTF8.self)

        #expect(frame.first == 158)
        #expect(json == "{\"request\":7,\"result\":\"no_account\"}")
    }

    @Test func aPairingAnswerOfBeforeTheCodeOfSixNumbersHasNoSuchCode() throws {
        let invitation = PairingInvitation(haven: HavenInfo(id: UUID(), name: "MacBook"), key: NoisePrivateKey().publicKey, addresses: Self.addresses, port: 42836, code: Data(SecureLink.newCode()).base64EncodedString())
        let withoutTheCode = LinkPairing(request: 19, invitation: invitation, expiresAt: Date(timeIntervalSince1970: 1_800_000_300))
        var withTheCode = withoutTheCode
        withTheCode.macCode = "048213"
        var decoder = LinkDecoder()

        let frame = LinkFrame.encode(.pairing(withoutTheCode))
        decoder.append(frame)

        #expect(!String(decoding: frame, as: UTF8.self).contains("macCode"))
        #expect(String(decoding: LinkFrame.encode(.pairing(withTheCode)), as: UTF8.self).contains("\"macCode\":\"048213\""))
        #expect(try decoder.next() == .pairing(withoutTheCode))
    }

    @Test func aHelloOfBeforeTheNotesSaysNothingAboutThem() throws {
        var decoder = LinkDecoder()
        decoder.append(WireFrame.frame(type: 128, Array("{\"client\":\"haven_app\",\"name\":\"Haven\",\"version\":4}".utf8)))

        let message = try decoder.next()

        #expect(message == .hello(LinkHello(client: .havenApp, name: "Haven")))
    }

    @Test func aChangeOfSettingsOfBeforeTheNotificationsHasNoValueForThem() throws {
        var decoder = LinkDecoder()
        decoder.append(WireFrame.frame(type: 145, Array("{\"request\":1,\"settings\":{\"keepsMacAwake\":false,\"listensOnHomeNetwork\":true,\"listensOnVPN\":false}}".utf8)))

        let message = try decoder.next()

        #expect(message == .changeSettings(ChangeSettings(request: 1, settings: SentSettings(keepsMacAwake: false, listensOnHomeNetwork: true, listensOnVPN: false))))
    }

    @Test func aChangeOfSettingsHasEachSettingOfTheHaven() throws {
        let settings = HavenSettings(awakeTime: .never, listensOnHomeNetwork: true, listensOnVPN: true, sendsNotifications: false, sendsCrashReports: false, removesFiles: .never, mcpAccess: .onlyLook)

        let sent = ChangeSettings(request: 1, settings: settings).settings

        #expect(sent == SentSettings(keepsMacAwake: false, awakeTime: .never, awakeWithLidClosed: false, listensOnHomeNetwork: true, listensOnVPN: true, sendsNotifications: false, sendsCrashReports: false, removesFiles: .never, mcpAccess: .onlyLook))
        #expect(HavenSettings().changed(by: sent) == settings)
    }
}
