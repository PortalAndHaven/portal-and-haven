import Darwin
import Testing
@testable import HavenCore

struct OutboxTests {
    private func socketPair() throws -> (Int32, Int32) {
        var ends: [Int32] = [-1, -1]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
        try Descriptor.setNonBlocking(ends[0])
        try Descriptor.setNonBlocking(ends[1])
        return (ends[0], ends[1])
    }

    private func readAll(_ descriptor: Int32) -> [UInt8] {
        var result: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while case .bytes(let count) = Descriptor.read(descriptor, into: &buffer) {
            result += buffer[..<count]
        }
        return result
    }

    @Test func theMessagesArriveInOrder() throws {
        let (writer, reader) = try socketPair()
        defer { Descriptor.close(writer); Descriptor.close(reader) }
        var outbox = Outbox()
        outbox.append([1, 2, 3])
        outbox.append([4, 5])

        let result = outbox.write(to: writer)

        #expect(result == .empty)
        #expect(outbox.isEmpty)
        #expect(readAll(reader) == [1, 2, 3, 4, 5])
    }

    @Test func aFullSocketKeepsTheRestForLater() throws {
        let (writer, reader) = try socketPair()
        defer { Descriptor.close(writer); Descriptor.close(reader) }
        var outbox = Outbox()
        let large = [UInt8](repeating: 7, count: 4 * 1024 * 1024)
        outbox.append(large)
        outbox.append([9])

        let first = outbox.write(to: writer)
        var received = readAll(reader)
        while outbox.write(to: writer) == .blocked {
            received += readAll(reader)
        }
        received += readAll(reader)

        #expect(first == .blocked)
        #expect(received == large + [9])
        #expect(outbox.byteCount == 0)
    }

    @Test func aDropKeepsTheMessageThatIsOnItsWay() throws {
        let (writer, reader) = try socketPair()
        defer { Descriptor.close(writer); Descriptor.close(reader) }
        var outbox = Outbox()
        let large = [UInt8](repeating: 7, count: 4 * 1024 * 1024)
        outbox.append(large)
        outbox.append([9, 9, 9])
        _ = outbox.write(to: writer)

        outbox.keepOnlyStartedFrame()
        var received = readAll(reader)
        while outbox.write(to: writer) == .blocked {
            received += readAll(reader)
        }
        received += readAll(reader)

        #expect(received == large)
    }

    @Test func aDropOfMessagesThatDidNotStartLeavesNothing() {
        var outbox = Outbox()
        outbox.append([1, 2, 3])

        outbox.keepOnlyStartedFrame()

        #expect(outbox.isEmpty)
    }

    @Test func aClosedSocketIsAFailure() throws {
        let (writer, reader) = try socketPair()
        defer { Descriptor.close(writer) }
        var enabled: Int32 = 1
        setsockopt(writer, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
        Descriptor.close(reader)

        #expect(resultOfAWriteAfterTheClose(to: writer) == .failed)
    }

    // Another test of this process can start a program with fork at this moment. The new child
    // then keeps a copy of the other end open for a moment, and a write still works in that time.
    private func resultOfAWriteAfterTheClose(to writer: Int32) -> OutboxResult {
        let deadline = ContinuousClock.now + .seconds(5)
        while true {
            var outbox = Outbox()
            outbox.append([1])
            let result = outbox.write(to: writer)
            guard result != .failed, ContinuousClock.now < deadline else {
                return result
            }
            usleep(1000)
        }
    }
}
