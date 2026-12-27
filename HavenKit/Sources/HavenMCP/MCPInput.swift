import Darwin
import Foundation
import Synchronization

// The input of the server, with one message on each line. The reader keeps each byte until the
// server took the line. So a new build that starts in the place of this process gets each byte that
// this process did not handle, and the agent loses no message.
package final class MCPInput: Sendable {
    private struct Buffer {
        var bytes: [UInt8]
        var ended = false
        var waiter: CheckedContinuation<Void, Never>?
        // The line that the server works on.
        var open: [UInt8]?
        // The bytes at the start that did not come from the agent for sure.
        var doubtful = 0
        var openIsDoubtful = false

        mutating func openNextLine() {
            open = takeLine()
            openIsDoubtful = open != nil && doubtful > 0
            doubtful = max(0, doubtful - (open.map { $0.count + 1 } ?? 0))
        }

        // A last line without a line end counts too.
        private mutating func takeLine() -> [UInt8]? {
            if let end = bytes.firstIndex(of: 0x0A) {
                let line = Array(bytes[..<end])
                bytes.removeSubrange(...end)
                return line
            }
            guard ended, !bytes.isEmpty else {
                return nil
            }
            defer { bytes = [] }
            return bytes
        }
    }

    private let buffer: Mutex<Buffer>

    package init(unread: MCPRestart.Unread = .init()) {
        buffer = Mutex(Buffer(bytes: Array(unread.bytes), doubtful: unread.isOfThisProcess ? 0 : unread.bytes.count))
    }

    // A thread reads the input, because a read waits until the agent writes.
    package static func read(from descriptor: Int32 = STDIN_FILENO, unread: MCPRestart.Unread = .init()) -> MCPInput {
        let input = MCPInput(unread: unread)
        Thread.detachNewThread { input.read(from: descriptor) }
        return input
    }

    // Nil at the end of the input. The line stays open until `release`.
    package func nextLine() async -> String? {
        while true {
            let (line, ended) = buffer.withLock { buffer in
                buffer.openNextLine()
                return (buffer.open, buffer.ended)
            }
            if let line {
                return String(decoding: line, as: UTF8.self)
            }
            guard !ended else {
                return nil
            }
            await withCheckedContinuation { continuation in
                let hasNews = buffer.withLock { buffer in
                    guard !buffer.ended, !buffer.bytes.contains(0x0A) else {
                        return true
                    }
                    buffer.waiter = continuation
                    return false
                }
                if hasNews {
                    continuation.resume()
                }
            }
        }
    }

    // True for an open line that did not come from the agent for sure, see `MCPRestart.Unread`.
    var openLineIsDoubtful: Bool {
        buffer.withLock { $0.openIsDoubtful }
    }

    func release() {
        buffer.withLock { $0.open = nil }
    }

    // No new bytes arrive while the body runs. So a new build that the body starts gets each byte.
    func withUnread(_ body: (Data) -> Void) {
        buffer.withLock { buffer in
            body(Data((buffer.open.map { $0 + [0x0A] } ?? []) + buffer.bytes))
        }
    }

    // An empty array is the end of the input.
    package func add(_ bytes: [UInt8]) {
        buffer.withLock { Self.add(bytes, to: &$0) }
    }

    private static func add(_ bytes: [UInt8], to buffer: inout Buffer) {
        buffer.ended = bytes.isEmpty
        buffer.bytes += bytes
        buffer.waiter?.resume()
        buffer.waiter = nil
    }

    // The read and the add happen in one lock, after poll says that bytes wait. So `withUnread`
    // never runs between a read and its add.
    private func read(from descriptor: Int32) {
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            var waiting = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            guard poll(&waiting, 1, -1) >= 0 || errno == EINTR else {
                add([])
                return
            }
            let ended = buffer.withLock { buffer in
                let count = Darwin.read(descriptor, &chunk, chunk.count)
                if count < 0, errno == EINTR || errno == EAGAIN {
                    return false
                }
                Self.add(count > 0 ? Array(chunk[..<count]) : [], to: &buffer)
                return count <= 0
            }
            if ended {
                return
            }
        }
    }
}
