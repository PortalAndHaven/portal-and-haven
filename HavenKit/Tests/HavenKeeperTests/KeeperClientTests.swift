import Darwin
import Foundation
import Testing
@testable import HavenCore
@testable import HavenKeeper
@testable import HavenWire

struct KeeperClientTests {
    private func socketPair() throws -> (Int32, Int32) {
        var ends: [Int32] = [-1, -1]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
        try Descriptor.setNonBlocking(ends[0])
        try Descriptor.setNonBlocking(ends[1])
        return (ends[0], ends[1])
    }

    private func drain(_ descriptor: Int32) {
        var buffer = [UInt8](repeating: 0, count: 256 * 1024)
        while case .bytes = Descriptor.read(descriptor, into: &buffer) {}
    }

    private func messages(from descriptor: Int32) throws -> [WireMessage] {
        var decoder = WireDecoder()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while case .bytes(let count) = Descriptor.read(descriptor, into: &buffer) {
            decoder.append(Array(buffer[..<count]))
        }
        var messages: [WireMessage] = []
        while let message = try decoder.next() {
            messages.append(message)
        }
        return messages
    }

    private func session(title: String) -> SessionInfo {
        SessionInfo(
            id: SessionID("abcdefgh")!,
            name: nil,
            command: ["/bin/sh"],
            workingDirectory: "/tmp",
            keeperProcess: 100,
            programProcess: 101,
            startedAt: Date(timeIntervalSince1970: 1_800_000_000),
            size: TerminalSize(columns: 80, rows: 24),
            terminalClients: 0,
            title: title
        )
    }

    private let liveOutput = WireFrame.encode(.output([UInt8](repeating: 2, count: 100)))

    @Test func aScreenThatIsOnItsWayDoesNotCountAsWaitingOutput() {
        let client = KeeperClient(descriptor: -1)

        client.sendScreen([UInt8](repeating: 1, count: 3_000_000))

        #expect(client.outbox.byteCount > 3_000_000)
        #expect(client.waitingOutputBytes == 0)
    }

    @Test func outputAfterAScreenCountsAsWaitingOutputUntilItIsSent() throws {
        let (writer, reader) = try socketPair()
        defer { Descriptor.close(writer); Descriptor.close(reader) }
        let client = KeeperClient(descriptor: writer)
        client.sendScreen([UInt8](repeating: 1, count: 3_000_000))
        client.outbox.append(liveOutput)

        let first = client.outbox.write(to: writer)
        let waitingWhileTheScreenIsOnItsWay = client.waitingOutputBytes
        while client.outbox.write(to: writer) == .blocked {
            drain(reader)
        }

        #expect(first == .blocked)
        #expect(waitingWhileTheScreenIsOnItsWay == liveOutput.count)
        #expect(client.waitingOutputBytes == 0)
    }

    @Test func aDropRemovesTheWaitingOutput() {
        let client = KeeperClient(descriptor: -1)
        client.outbox.append(liveOutput)
        client.outbox.append(liveOutput)

        client.dropWaitingOutput()

        #expect(client.waitingOutputBytes == 0)
        #expect(client.outbox.isEmpty)
    }

    @Test func aWatcherThatKeepsUpGetsEachChangeOfTheSession() throws {
        let (writer, reader) = try socketPair()
        defer { Descriptor.close(writer); Descriptor.close(reader) }
        let client = KeeperClient(descriptor: writer)
        let frameSize = WireFrame.encode(.info(session(title: "title 1"))).count

        client.sendSession(session(title: "title 1"), limit: 2 * frameSize)
        client.sendSession(session(title: "title 2"), limit: 2 * frameSize)
        let result = client.outbox.write(to: writer)

        #expect(result == .empty)
        #expect(try messages(from: reader) == [.info(session(title: "title 1")), .info(session(title: "title 2"))])
    }

    @Test func aWatcherThatIsTooFarBehindGetsOnlyTheNewestData() throws {
        let (writer, reader) = try socketPair()
        defer { Descriptor.close(writer); Descriptor.close(reader) }
        let client = KeeperClient(descriptor: writer)
        let frameSize = WireFrame.encode(.info(session(title: "title 1"))).count

        client.sendSession(session(title: "title 1"), limit: 2 * frameSize)
        client.sendSession(session(title: "title 2"), limit: 2 * frameSize)
        client.sendSession(session(title: "title 3"), limit: 2 * frameSize)
        let result = client.outbox.write(to: writer)

        #expect(result == .empty)
        #expect(try messages(from: reader) == [.info(session(title: "title 3"))])
        #expect(client.knownSession == session(title: "title 3"))
    }

    @Test func aClientThatAsksAgainAndDoesNotReadGetsNoMoreAnswers() throws {
        let (writer, reader) = try socketPair()
        defer { Descriptor.close(writer); Descriptor.close(reader) }
        let client = KeeperClient(descriptor: writer)
        let frameSize = WireFrame.encode(.info(session(title: "title"))).count

        for _ in 0..<5 {
            client.answer(with: session(title: "title"), limit: 2 * frameSize)
        }
        let result = client.outbox.write(to: writer)

        #expect(result == .empty)
        #expect(try messages(from: reader).count == 2)
    }
}
