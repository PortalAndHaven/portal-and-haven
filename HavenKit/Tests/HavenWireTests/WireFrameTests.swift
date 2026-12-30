import Foundation
import Testing
@testable import HavenCore
@testable import HavenWire

struct WireFrameTests {
    @Test(arguments: [Int32.min, -1, 0, 128, Int32.max])
    func aSignalThatDoesNotExistGivesTheCodeOfAnError(_ signal: Int32) {
        #expect(ProgramExit(code: nil, signal: signal).shellCode == 1)
    }

    @Test func aSignalGivesTheCodeOfAShell() {
        #expect(ProgramExit(code: nil, signal: 9).shellCode == 137)
        #expect(ProgramExit(code: 3, signal: nil).shellCode == 3)
    }

    @Test func aSizeLargerThanEachScreenIsNotUsable() {
        #expect(TerminalSize(columns: 1000, rows: 500).isUsable)
        #expect(!TerminalSize(columns: 65535, rows: 40).isUsable)
        #expect(!TerminalSize(columns: 80, rows: 65535).isUsable)
        #expect(!TerminalSize(columns: 0, rows: 40).isUsable)
    }

    @Test func aReaderWithALimitRefusesALargerMessageAtItsHeader() throws {
        var frames = FrameReader()
        frames.maximumPayload = 10
        frames.append(WireFrame.frame(type: 1, [UInt8](repeating: 0, count: 10)))
        let small = try frames.next()
        frames.append([1, 11, 0, 0, 0])

        #expect(small?.payload.count == 10)
        #expect(throws: WireError.payloadTooLarge(11)) {
            try frames.next()
        }
    }

    private static let info = SessionInfo(
        id: SessionID("abcdefgh")!,
        name: "ticket-1",
        command: ["claude", "--continue"],
        workingDirectory: "/tmp/project",
        keeperProcess: 100,
        programProcess: 101,
        startedAt: Date(timeIntervalSince1970: 1_800_000_000),
        size: TerminalSize(columns: 120, rows: 40, cellWidth: 8, cellHeight: 17),
        terminalClients: 2,
        title: "a title"
    )

    private static let messages: [WireMessage] = [
        .hello(Hello(kind: .terminal, size: TerminalSize(columns: 80, rows: 24))),
        .hello(Hello(kind: .terminal, size: TerminalSize(columns: 80, rows: 24), followsTheSize: true)),
        .hello(Hello(kind: .control)),
        .hello(Hello(kind: .watcher)),
        .input(Array("ls\r".utf8)),
        .input([]),
        .reply(Array("\u{1B}[?62;22c".utf8)),
        .focus(true),
        .focus(false),
        .resize(TerminalSize(columns: 100, rows: 30, cellWidth: 9, cellHeight: 18)),
        .detach,
        .infoRequest,
        .endProgram,
        .detachClients,
        .startText(Array("/ticket TT-415".utf8)),
        .programIsReady,
        .clearScreen,
        .welcome(Welcome(session: info)),
        .welcome(Welcome(session: info, clearsTheScreen: true)),
        .output([0x00, 0xFF, 0x1B, 0x5B]),
        .programExit(ProgramExit(code: 3, signal: nil)),
        .programExit(ProgramExit(code: nil, signal: 9)),
        .programExit(ProgramExit(code: 1, signal: nil, requested: true)),
        .info(info),
        .info(SessionInfo(
            id: SessionID("abcdefgh")!,
            name: nil,
            command: [],
            workingDirectory: "/tmp/project",
            keeperProcess: 100,
            programProcess: 101,
            startedAt: Date(timeIntervalSince1970: 1_800_000_000),
            size: TerminalSize(columns: 80, rows: 24),
            terminalClients: 0,
            title: nil,
            activity: .needsInput,
            activityText: "Run the tests?"
        )),
        .detached,
        .refused("The version is too old."),
        .sessionSize(SessionSizeNote(size: TerminalSize(columns: 137, rows: 48, cellWidth: 14, cellHeight: 29), isOfThisWindow: false)),
        .sessionSize(SessionSizeNote(size: TerminalSize(columns: 72, rows: 63), isOfThisWindow: true)),
    ]

    @Test(arguments: messages)
    func aMessageSurvivesTheWire(message: WireMessage) throws {
        var decoder = WireDecoder()

        decoder.append(WireFrame.encode(message))

        #expect(try decoder.next() == message)
        #expect(try decoder.next() == nil)
    }

    @Test func messagesArriveInOrderWhenTheBytesComeInSmallPieces() throws {
        let bytes = Self.messages.flatMap(WireFrame.encode)
        var decoder = WireDecoder()
        var received: [WireMessage] = []

        for byte in bytes {
            decoder.append([byte])
            while let message = try decoder.next() {
                received.append(message)
            }
        }

        #expect(received == Self.messages)
    }

    @Test func theOutputFrameIsTheSameAsTheOutputMessage() {
        let bytes: [UInt8] = Array("some output".utf8)

        let frame = bytes.withUnsafeBytes { WireFrame.encodeOutput($0) }

        #expect(frame == WireFrame.encode(.output(bytes)))
    }

    @Test func aLargePieceOfOutputGoesInMoreThanOneMessage() throws {
        let bytes = (0..<2500).map { UInt8(truncatingIfNeeded: $0) }
        var decoder = WireDecoder()
        var received: [UInt8] = []
        var messages = 0

        for frame in WireFrame.encodeOutput(bytes, piece: 1000) {
            decoder.append(frame)
            while case .output(let piece) = try decoder.next() {
                received += piece
                messages += 1
            }
        }

        #expect(messages == 3)
        #expect(received == bytes)
        #expect(WireFrame.encodeOutput([], piece: 1000).isEmpty)
        #expect(WireFrame.largestOutputPiece < WireFrame.maximumPayload)
    }

    @Test func anUnknownTypeIsAnError() {
        var decoder = WireDecoder()
        decoder.append([200, 0, 0, 0, 0])

        #expect(throws: WireError.unknownType(200)) {
            _ = try decoder.next()
        }
    }

    @Test func aMessageThatIsTooLargeIsAnError() {
        var decoder = WireDecoder()
        decoder.append([65, 0xFF, 0xFF, 0xFF, 0x7F])

        #expect(throws: WireError.payloadTooLarge(0x7FFF_FFFF)) {
            _ = try decoder.next()
        }
    }

    @Test func badJSONIsAnError() {
        var decoder = WireDecoder()
        decoder.append([1, 2, 0, 0, 0] + Array("{]".utf8))

        #expect(throws: WireError.badPayload(1)) {
            _ = try decoder.next()
        }
    }

    @Test func aHelloOfBeforeTheSizeMessageDoesNotAskForIt() throws {
        var decoder = WireDecoder()
        let json = Array("{\"kind\":\"terminal\",\"size\":{\"cellHeight\":0,\"cellWidth\":0,\"columns\":80,\"rows\":24},\"version\":1}".utf8)
        decoder.append([1, UInt8(json.count), 0, 0, 0] + json)

        guard case .hello(let hello) = try decoder.next() else {
            Issue.record("The message is no hello.")
            return
        }

        #expect(hello.followsTheSize == nil)
        #expect(hello == Hello(kind: .terminal, size: TerminalSize(columns: 80, rows: 24)))
    }

    @Test func aHelloThatDoesNotFollowTheSizeHasNoPartForItInTheJSON() {
        let frame = WireFrame.encode(.hello(Hello(kind: .terminal, size: TerminalSize(columns: 80, rows: 24))))

        let json = String(decoding: frame.dropFirst(WireFrame.headerLength), as: UTF8.self)

        #expect(!json.contains("followsTheSize"))
    }

    @Test func theEndOfAnOlderKeeperCanBeRead() throws {
        var decoder = WireDecoder()
        let json = Array("{\"code\":0,\"signal\":2}".utf8)
        decoder.append([66, UInt8(json.count), 0, 0, 0] + json)

        #expect(try decoder.next() == .programExit(ProgramExit(code: 0, signal: 2)))
    }

    @Test func theSessionOfAKeeperOfBeforeTheSignalsHasNoActivity() throws {
        var decoder = WireDecoder()
        let json = "{\"command\":[],\"id\":\"abcdefgh\",\"keeperProcess\":100,\"programProcess\":101,\"size\":{\"cellHeight\":0,\"cellWidth\":0,\"columns\":80,\"rows\":24},\"startedAt\":1800000000000,\"terminalClients\":0,\"workingDirectory\":\"/tmp/project\"}"
        decoder.append(WireFrame.frame(type: 67, Array(json.utf8)))

        guard case .info(let info) = try decoder.next() else {
            Issue.record("The message is no session.")
            return
        }

        #expect(info.activity == nil)
        #expect(info.activityText == nil)
    }

    @Test func aSessionWithoutAnActivityHasNoPartForItInTheJSON() {
        let frame = WireFrame.encode(.info(Self.info))

        let json = String(decoding: frame.dropFirst(WireFrame.headerLength), as: UTF8.self)

        #expect(!json.contains("activity"))
    }

    @Test func theExitCodeFollowsTheShell() {
        #expect(ProgramExit(code: 0, signal: nil).shellCode == 0)
        #expect(ProgramExit(code: 7, signal: nil).shellCode == 7)
        #expect(ProgramExit(code: nil, signal: 15).shellCode == 143)
    }
}
