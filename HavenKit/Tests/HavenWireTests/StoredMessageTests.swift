import Foundation
import Testing
@testable import HavenCore
@testable import HavenLink
@testable import HavenNoise
@testable import HavenWire

// The messages of the start of a connection, as the build of December 2026 sends them. After an
// update of Haven, a Portal and a session of an older release still send and read these bytes.
// So a change that breaks one of these tests breaks an older Portal or an older session. See
// "The rule for versions" in docs/connection-design.md.
struct StoredMessageTests {
    struct Stored: Sendable, CustomTestStringConvertible {
        let name: String
        let type: UInt8
        let content: String

        var testDescription: String { name }

        var bytes: [UInt8] { WireFrame.frame(type: type, Array(content.utf8)) }
    }

    private static let haven = HavenInfo(id: UUID(uuidString: "0E984725-C51C-4BF4-9960-E1C80E27ABA0")!, name: "MacBook Pro")
    private static let havenJSON = "{\"id\":\"0E984725-C51C-4BF4-9960-E1C80E27ABA0\",\"name\":\"MacBook Pro\"}"
    private static let device = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!
    private static let session = SessionID("abcdefgh")!
    private static let size = TerminalSize(columns: 120, rows: 40, cellWidth: 8, cellHeight: 17)
    private static let sizeJSON = "{\"cellHeight\":17,\"cellWidth\":8,\"columns\":120,\"rows\":40}"

    private static let info = SessionInfo(
        id: session,
        name: "ticket-1",
        command: ["claude", "--continue"],
        workingDirectory: "/tmp/project",
        keeperProcess: 100,
        programProcess: 101,
        startedAt: Date(timeIntervalSince1970: 1_800_000_000),
        size: size,
        terminalClients: 2,
        title: "a title"
    )
    // The encoder of Foundation writes "/" as "\/".
    private static let infoJSON = "{\"command\":[\"claude\",\"--continue\"],\"id\":\"abcdefgh\",\"keeperProcess\":100,\"name\":\"ticket-1\",\"programProcess\":101,\"size\":\(sizeJSON),\"startedAt\":1800000000000,\"terminalClients\":2,\"title\":\"a title\",\"workingDirectory\":\"\\/tmp\\/project\"}"

    private static let linkMessages: [(Stored, LinkMessage)] = [
        (
            Stored(name: "hello of Portal on an iPhone", type: 128, content: "{\"client\":\"portal\",\"device\":\"iphone\",\"followsColorsAndFont\":true,\"followsTemplates\":true,\"name\":\"iPhone\",\"version\":4}"),
            .hello(LinkHello(client: .portal, name: "iPhone", device: .iPhone, followsTemplates: true, followsColorsAndFont: true))
        ),
        (
            Stored(name: "hello of Portal on the Mac with Haven", type: 128, content: "{\"client\":\"portal\",\"followsColorsAndFont\":true,\"followsTemplates\":true,\"name\":\"Portal\",\"version\":4}"),
            .hello(LinkHello(client: .portal, name: "Portal", followsTemplates: true, followsColorsAndFont: true))
        ),
        (
            Stored(name: "hello of the Haven app", type: 128, content: "{\"client\":\"haven_app\",\"name\":\"Haven\",\"version\":4,\"writesNotes\":true}"),
            .hello(LinkHello(client: .havenApp, name: "Haven", writesNotes: true))
        ),
        (
            Stored(name: "hello of the haven tool", type: 128, content: "{\"client\":\"tool\",\"name\":\"haven\",\"version\":4}"),
            .hello(LinkHello(client: .tool, name: "haven"))
        ),
        (
            Stored(name: "welcome for a device", type: 192, content: "{\"addresses\":[{\"address\":\"192.168.1.20\",\"kind\":\"home_network\"},{\"address\":\"100.64.0.10\",\"kind\":\"vpn\"}],\"colorsAndFont\":\"portal_dark\",\"device\":\"6F9619FF-8B86-D011-B42D-00C04FC964FF\",\"haven\":\(havenJSON),\"macKind\":\"laptop\",\"makesNotes\":true,\"port\":42836,\"version\":4}"),
            .welcome(LinkWelcome(
                haven: haven,
                addresses: [
                    HavenAddress(kind: .homeNetwork, address: NetworkAddress("192.168.1.20")!),
                    HavenAddress(kind: .vpn, address: NetworkAddress("100.64.0.10")!),
                ],
                port: 42836,
                device: device,
                macKind: .laptop,
                makesNotes: true,
                colorsAndFont: .portalDark
            ))
        ),
        (
            Stored(name: "welcome for a client on the Mac with Haven", type: 192, content: "{\"addresses\":[],\"colorsAndFont\":\"from_haven\",\"haven\":\(havenJSON),\"macKind\":\"desktop\",\"makesNotes\":true,\"version\":4}"),
            .welcome(LinkWelcome(haven: haven, macKind: .desktop, makesNotes: true, colorsAndFont: .fromHaven))
        ),
        (
            Stored(name: "refused", type: 193, content: "{\"reason\":\"Haven only accepts apps from its own developer.\"}"),
            .refused(LinkRefusal(reason: "Haven only accepts apps from its own developer."))
        ),
        (
            Stored(name: "open session", type: 138, content: "{\"session\":\"abcdefgh\",\"version\":4}"),
            .openSession(OpenSession(session: session))
        ),
        (
            Stored(name: "session opened", type: 201, content: ""),
            .sessionOpened
        ),
    ]

    private static let keeperMessages: [(Stored, WireMessage)] = [
        (
            Stored(name: "hello of a window", type: 1, content: "{\"followsTheSize\":true,\"kind\":\"terminal\",\"size\":\(sizeJSON),\"version\":1}"),
            .hello(Hello(kind: .terminal, size: size, followsTheSize: true))
        ),
        (
            Stored(name: "hello of the daemon", type: 1, content: "{\"kind\":\"watcher\",\"version\":1}"),
            .hello(Hello(kind: .watcher))
        ),
        (
            Stored(name: "hello of the haven tool", type: 1, content: "{\"kind\":\"control\",\"version\":1}"),
            .hello(Hello(kind: .control))
        ),
        (
            Stored(name: "welcome of a session", type: 64, content: "{\"session\":\(infoJSON),\"version\":1}"),
            .welcome(Welcome(session: info))
        ),
        (
            Stored(name: "refused by a session", type: 69, content: "This session and this app use different versions (1 and 2), so the session can't be shown here."),
            .refused("This session and this app use different versions (1 and 2), so the session can't be shown here.")
        ),
    ]

    @Test func theThreeVersionNumbersStay() {
        #expect(SecureLink.version == 1)
        #expect(LinkProtocol.version == 4)
        #expect(WireProtocol.version == 1)
    }

    @Test(arguments: zip(linkMessages.map(\.0), linkMessages.map(\.1)))
    func aStoredMessageOfTheDaemonSocketStillReadsTheSame(stored: Stored, message: LinkMessage) throws {
        var decoder = LinkDecoder()

        decoder.append(stored.bytes)

        #expect(try decoder.next() == message)
        #expect(try decoder.next() == nil)
    }

    @Test(arguments: zip(linkMessages.map(\.0), linkMessages.map(\.1)))
    func aMessageOfTheDaemonSocketStillHasTheStoredBytes(stored: Stored, message: LinkMessage) {
        let frame = LinkFrame.encode(message)

        #expect(frame.first == stored.type)
        #expect(String(decoding: frame.dropFirst(WireFrame.headerLength), as: UTF8.self) == stored.content)
        #expect(frame == stored.bytes)
    }

    @Test(arguments: zip(keeperMessages.map(\.0), keeperMessages.map(\.1)))
    func aStoredMessageOfASessionStillReadsTheSame(stored: Stored, message: WireMessage) throws {
        var decoder = WireDecoder()

        decoder.append(stored.bytes)

        #expect(try decoder.next() == message)
        #expect(try decoder.next() == nil)
    }

    @Test(arguments: zip(keeperMessages.map(\.0), keeperMessages.map(\.1)))
    func aMessageOfASessionStillHasTheStoredBytes(stored: Stored, message: WireMessage) {
        let frame = WireFrame.encode(message)

        #expect(frame.first == stored.type)
        #expect(String(decoding: frame.dropFirst(WireFrame.headerLength), as: UTF8.self) == stored.content)
        #expect(frame == stored.bytes)
    }

    // A newer release adds a part to a message. The program of this build must read the rest.
    @Test func aMessageOfTheDaemonSocketWithAPartOfANewerReleaseStillReads() throws {
        var decoder = LinkDecoder()
        decoder.append(WireFrame.frame(type: 128, Array("{\"client\":\"portal\",\"name\":\"Portal\",\"partOfANewerRelease\":{\"number\":1},\"version\":4}".utf8)))
        decoder.append(WireFrame.frame(type: 192, Array("{\"addresses\":[],\"haven\":\(Self.havenJSON),\"partOfANewerRelease\":[true],\"version\":4}".utf8)))
        decoder.append(WireFrame.frame(type: 138, Array("{\"partOfANewerRelease\":\"text\",\"session\":\"abcdefgh\",\"version\":4}".utf8)))

        #expect(try decoder.next() == .hello(LinkHello(client: .portal, name: "Portal")))
        #expect(try decoder.next() == .welcome(LinkWelcome(haven: Self.haven)))
        #expect(try decoder.next() == .openSession(OpenSession(session: Self.session)))
    }

    @Test func aMessageOfASessionWithAPartOfANewerReleaseStillReads() throws {
        var decoder = WireDecoder()
        decoder.append(WireFrame.frame(type: 1, Array("{\"kind\":\"watcher\",\"partOfANewerRelease\":true,\"version\":1}".utf8)))
        decoder.append(WireFrame.frame(type: 64, Array("{\"partOfANewerRelease\":{\"number\":1},\"session\":\(Self.infoJSON),\"version\":1}".utf8)))

        #expect(try decoder.next() == .hello(Hello(kind: .watcher)))
        #expect(try decoder.next() == .welcome(Welcome(session: Self.info)))
    }

    // A keeper of before the clear closes a window that sends it `clear screen`. So a window
    // must see in the welcome if the keeper knows that message.
    @Test func aWelcomeOfASessionOfBeforeTheClearDoesNotSayThatItClears() throws {
        var decoder = WireDecoder()
        decoder.append(WireFrame.frame(type: 64, Array("{\"session\":\(Self.infoJSON),\"version\":1}".utf8)))

        guard case .welcome(let welcome) = try decoder.next() else {
            Issue.record("The message is no welcome.")
            return
        }

        #expect(welcome.clearsTheScreen == nil)
    }

    @Test func aWelcomeOfASessionSaysThatItClearsOnlyWhenItDoes() {
        let with = String(decoding: WireFrame.encode(.welcome(Welcome(session: Self.info, clearsTheScreen: true))), as: UTF8.self)
        let without = String(decoding: WireFrame.encode(.welcome(Welcome(session: Self.info))), as: UTF8.self)

        #expect(with.contains("\"clearsTheScreen\":true"))
        #expect(!without.contains("clearsTheScreen"))
    }

    // The haven tool gives the session next to which a new session starts. A Haven of before
    // this part ignores it. A session with no such session keeps the stored bytes above.
    @Test func theDataOfASessionTellsTheSessionNextToItOnlyWhenTheToolGaveOne() throws {
        var next = Self.info
        next.nextTo = SessionID("abcd2345")
        let with = WireFrame.encode(.welcome(Welcome(session: next)))
        let without = String(decoding: WireFrame.encode(.welcome(Welcome(session: Self.info))), as: UTF8.self)
        var decoder = WireDecoder()
        decoder.append(with)

        #expect(String(decoding: with, as: UTF8.self).contains("\"nextTo\":\"abcd2345\""))
        #expect(!without.contains("nextTo"))
        #expect(try decoder.next() == .welcome(Welcome(session: next)))
    }

    @Test func theRequestForAClearHasTheTypeTwelveAndNoContent() {
        #expect(WireFrame.encode(.clearScreen) == [12, 0, 0, 0, 0])
    }

    @Test func aWelcomeOfAHavenOfBeforeTheBuildHasNoBuild() throws {
        var decoder = LinkDecoder()
        decoder.append(WireFrame.frame(type: 192, Array("{\"addresses\":[],\"colorsAndFont\":\"from_haven\",\"haven\":\(Self.havenJSON),\"macKind\":\"laptop\",\"makesNotes\":true,\"version\":4}".utf8)))

        guard case .welcome(let welcome) = try decoder.next() else {
            Issue.record("The message is no welcome.")
            return
        }

        #expect(welcome.build == nil)
        #expect(welcome.haven == Self.haven)
    }

    @Test func aWelcomeOfAHavenOfBeforeTheFilesDoesNotSayThatItTakesThem() throws {
        var decoder = LinkDecoder()
        decoder.append(WireFrame.frame(type: 192, Array("{\"addresses\":[],\"haven\":\(Self.havenJSON),\"version\":4}".utf8)))

        guard case .welcome(let welcome) = try decoder.next() else {
            Issue.record("The message is no welcome.")
            return
        }

        #expect(welcome.takesFiles == nil)
        #expect(welcome.localName == nil)
        #expect(!String(decoding: LinkFrame.encode(.welcome(LinkWelcome(haven: Self.haven))), as: UTF8.self).contains("takesFiles"))
    }

    // The bytes of a piece are base64 text in the JSON. The encoder writes "/" as "\/".
    @Test func aPieceOfAFileAndItsAnswerHaveTheseBytes() throws {
        let piece = StoreFile(request: 7, file: Self.device, name: "image.png", bytes: Data([255, 255, 255, 0]), isLast: true)
        let stored = "{\"bytes\":\"\\/\\/\\/\\/AA==\",\"file\":\"6F9619FF-8B86-D011-B42D-00C04FC964FF\",\"isLast\":true,\"name\":\"image.png\",\"request\":7}"
        let answer = "{\"path\":\"\\/tmp\\/image-1a2b3c4d.png\",\"request\":7}"

        #expect(LinkFrame.encode(.storeFile(piece)) == WireFrame.frame(type: 165, Array(stored.utf8)))
        #expect(LinkFrame.encode(.done(LinkDone(request: 7, path: "/tmp/image-1a2b3c4d.png"))) == WireFrame.frame(type: 198, Array(answer.utf8)))
        #expect(LinkFrame.encode(.done(LinkDone(request: 7))) == WireFrame.frame(type: 198, Array("{\"request\":7}".utf8)))
    }

    @Test func aPieceTellsItsSessionAndAPieceOfAnOlderPortalDoesNot() throws {
        let with = StoreFile(request: 7, file: Self.device, name: "image.png", bytes: Data(), isLast: true, session: Self.session)
        let stored = "{\"bytes\":\"\",\"file\":\"6F9619FF-8B86-D011-B42D-00C04FC964FF\",\"isLast\":true,\"name\":\"image.png\",\"request\":7"
        var decoder = LinkDecoder()

        decoder.append(WireFrame.frame(type: 165, Array("\(stored)}".utf8)))

        #expect(LinkFrame.encode(.storeFile(with)) == WireFrame.frame(type: 165, Array("\(stored),\"session\":\"abcdefgh\"}".utf8)))
        guard case .storeFile(let older) = try decoder.next() else {
            Issue.record("The message is no piece of a file.")
            return
        }
        #expect(older.session == nil)
    }

    @Test func aWelcomeOfAHavenOfBeforeTheViewerDoesNotSayThatItGivesFiles() throws {
        var decoder = LinkDecoder()
        decoder.append(WireFrame.frame(type: 192, Array("{\"addresses\":[],\"haven\":\(Self.havenJSON),\"takesFiles\":true,\"version\":4}".utf8)))

        guard case .welcome(let welcome) = try decoder.next() else {
            Issue.record("The message is no welcome.")
            return
        }

        #expect(welcome.takesFiles == true)
        #expect(welcome.givesFiles == nil)
        #expect(!String(decoding: LinkFrame.encode(.welcome(LinkWelcome(haven: Self.haven))), as: UTF8.self).contains("givesFiles"))
    }

    @Test func theRequestForAFileAndItsAnswerHaveTheseBytes() {
        let first = "{\"offset\":0,\"path\":\"app\\/User.php\",\"request\":7,\"session\":\"abcdefgh\"}"
        let second = "{\"offset\":4,\"path\":\"app\\/User.php\",\"request\":8,\"session\":\"abcdefgh\",\"version\":\"1.2\"}"
        let answer = "{\"bytes\":\"\\/\\/\\/\\/AA==\",\"isLast\":true,\"name\":\"User.php\",\"path\":\"\\/shop\\/User.php\",\"request\":7,\"size\":4,\"version\":\"1.2\"}"

        #expect(LinkFrame.encode(.readFile(ReadFile(request: 7, session: Self.session, path: "app/User.php"))) == WireFrame.frame(type: 166, Array(first.utf8)))
        #expect(LinkFrame.encode(.readFile(ReadFile(request: 8, session: Self.session, path: "app/User.php", offset: 4, version: "1.2"))) == WireFrame.frame(type: 166, Array(second.utf8)))
        #expect(LinkFrame.encode(.filePiece(LinkFilePiece(request: 7, name: "User.php", size: 4, version: "1.2", bytes: Data([255, 255, 255, 0]), isLast: true, path: "/shop/User.php"))) == WireFrame.frame(type: 216, Array(answer.utf8)))
    }

    @Test func aWelcomeTellsTheBuildOnlyWhenItHasOne() throws {
        let build = "21A1CA82-0410-3D9A-B227-2E48FB108268"
        let with = LinkWelcome(haven: Self.haven, build: build)
        var decoder = LinkDecoder()

        let frame = LinkFrame.encode(.welcome(with))
        decoder.append(frame)

        #expect(String(decoding: frame, as: UTF8.self).contains("\"build\":\"\(build)\""))
        #expect(!String(decoding: LinkFrame.encode(.welcome(LinkWelcome(haven: Self.haven))), as: UTF8.self).contains("build"))
        #expect(try decoder.next() == .welcome(with))
    }
}
