import Darwin
import Foundation
import HavenTestSupport
import Synchronization
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenWire

// The clear key of a window of Portal, through the background program to the keeper.
struct ClearScreenTests {
    // A Haven with one session whose keeper is of before `clear screen`: its welcome does not say
    // that it clears the screen. It keeps the type of each message that it gets after the hello.
    // Such a keeper closes a window that sends it a type that it does not know.
    private final class HavenWithAnOlderKeeper: Sendable {
        let socket: URL
        private let listener: Int32
        private let types = Mutex<[UInt8]>([])

        init(in folder: URL, session: SessionID) throws {
            socket = folder.appending(path: "older-haven.sock", directoryHint: .notDirectory)
            listener = try UnixSocket.listen(at: socket)
            let info = SessionInfo(
                id: session,
                name: nil,
                command: [],
                workingDirectory: "/tmp",
                keeperProcess: 100,
                programProcess: 101,
                startedAt: Date(timeIntervalSince1970: 1_800_000_000),
                size: TerminalSize(columns: 80, rows: 24),
                terminalClients: 1,
                title: nil
            )
            let welcome = WireFrame.encode(.welcome(Welcome(session: info)))
            Thread.detachNewThread { [self] in serve(welcome: welcome) }
        }

        var typesAfterTheHello: [UInt8] {
            types.withLock { $0 }
        }

        func close() {
            Descriptor.close(listener)
        }

        private func serve(welcome: [UInt8]) {
            guard Descriptor.waitUntilReadable(listener, milliseconds: 10000), let window = try? UnixSocket.accept(listener) else {
                return
            }
            defer { Descriptor.close(window) }

            var frames = FrameReader()
            var buffer = [UInt8](repeating: 0, count: 16 * 1024)
            var greetings = 0
            while Descriptor.waitUntilReadable(window, milliseconds: 10000) {
                switch Descriptor.read(window, into: &buffer) {
                case .bytes(let count):
                    frames.append(Array(buffer[..<count]))
                case .wouldBlock:
                    continue
                case .closed, .failed:
                    return
                }
                while let frame = try? frames.next() {
                    switch greetings {
                    case 0: try? Descriptor.writeAll(window, LinkFrame.encode(.sessionOpened))
                    case 1: try? Descriptor.writeAll(window, welcome)
                    default: types.withLock { $0.append(frame.type) }
                    }
                    greetings += 1
                }
            }
        }
    }

    private static let inputType: UInt8 = 2
    private static let clearScreenType: UInt8 = 12

    // A window of Portal on the session, with the text that it got.
    private func window(on id: SessionID, of haven: TestHaven) throws -> (stream: SessionStream, text: @Sendable () -> String) {
        let stream = SessionStream(session: id, socket: haven.paths.daemonSocket)
        let output = Recorder<Data>()
        stream.onOutput = { output.add($0) }
        stream.layoutChanged(to: haven.size)
        stream.engineChanged(columns: haven.size.columns, rows: haven.size.rows)
        _ = try haven.wait { !output.all.isEmpty }
        return (stream, { String(decoding: output.all.reduce(Data(), +), as: UTF8.self) })
    }

    @Test func aWindowThatOpensAfterAClearOfAnotherWindowGetsNoOlderOutput() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let id = try haven.launchKeeper(in: haven.userHome)
        _ = try haven.wait { (try? KeeperConnection.open(session: id, throughDaemon: haven.paths.daemonSocket, hello: Hello(kind: .control))) != nil }
        let first = try window(on: id, of: haven)
        first.stream.typed(Data("seq 1 300; echo end-$((1+1))-list\r".utf8))
        #expect(try haven.wait { first.text().contains("end-2-list") })

        let asked = first.stream.clearScreen()
        #expect(try haven.wait { first.text().contains("\u{1B}[3J") })
        first.stream.leave()
        let second = try window(on: id, of: haven)
        defer { second.stream.leave() }
        second.stream.typed(Data("echo after-$((1+1))-clear\r".utf8))

        #expect(asked)
        #expect(try haven.wait { second.text().contains("after-2-clear") })
        #expect(!second.text().contains("end-2-list"))
        #expect(!second.text().contains("299"))
    }

    @Test func aStreamWithoutAConnectionAsksNoKeeper() throws {
        let stream = SessionStream(session: try #require(SessionID("abcdefgh")), socket: URL(filePath: "/tmp/no-haven-here.sock"))

        #expect(!stream.clearScreen())
    }

    @Test func aKeeperOfBeforeTheClearGetsNoMessageThatItDoesNotKnow() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let id = try #require(SessionID("abcdefgh"))
        let older = try HavenWithAnOlderKeeper(in: haven.paths.home, session: id)
        defer { older.close() }
        let stream = SessionStream(session: id, socket: older.socket)
        defer { stream.leave() }
        stream.layoutChanged(to: haven.size)
        stream.engineChanged(columns: haven.size.columns, rows: haven.size.rows)
        stream.typed(Data("a".utf8))
        #expect(try haven.wait { older.typesAfterTheHello.contains(Self.inputType) })

        let asked = stream.clearScreen()
        stream.typed(Data("b".utf8))

        #expect(!asked)
        #expect(try haven.wait { older.typesAfterTheHello.filter { $0 == Self.inputType }.count == 2 })
        #expect(!older.typesAfterTheHello.contains(Self.clearScreenType))
    }
}
