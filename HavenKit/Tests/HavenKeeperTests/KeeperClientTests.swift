import Darwin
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
}
