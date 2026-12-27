import Darwin
import Foundation
import HavenCore

// Passes the bytes of two sockets on to each other, on the thread of the caller. The connection of
// a device uses it with the encryption, and Portal for the Mac uses it for the haven tool.
enum BytePump {
    // Each side stops to read while the other side has this much to take. So the memory does not grow.
    private static let mostWaitingBytes = 1024 * 1024
    private static let closeTime = Duration.seconds(2)

    // Runs until one side closes. Then the other side gets what still waits for it. After that,
    // the two sockets close. The sockets must not block.
    //
    // `opened` gives the content of the bytes that came from the network, and says if the rest is
    // broken. `sealed` gives the bytes for the network, or nil when that is not possible. After
    // `willClose`, the numbers of the two sockets can belong to other files.
    static func run(
        network: Int32,
        inner: Int32,
        opened: ([UInt8]) -> (content: [[UInt8]], isBroken: Bool),
        sealed: ([UInt8]) -> [UInt8]?,
        willClose: () -> Void = {}
    ) {
        var toNetwork = Outbox()
        var toInner = Outbox()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        var networkEnded = false
        var innerEnded = false
        var closeDeadline: ContinuousClock.Instant?
        let clock = ContinuousClock()

        defer {
            willClose()
            Descriptor.close(network)
            Descriptor.close(inner)
        }

        while true {
            let ended = networkEnded || innerEnded
            if ended {
                // What waits for a side that is gone has no use.
                if networkEnded { toNetwork = Outbox() }
                if innerEnded { toInner = Outbox() }
                let deadline = closeDeadline ?? (clock.now + closeTime)
                closeDeadline = deadline
                if (toNetwork.isEmpty && toInner.isEmpty) || clock.now >= deadline {
                    return
                }
            }

            var entries = [
                entry(network, read: !ended && toInner.byteCount < mostWaitingBytes, write: !toNetwork.isEmpty),
                entry(inner, read: !ended && toNetwork.byteCount < mostWaitingBytes, write: !toInner.isEmpty),
            ]
            let ready = poll(&entries, 2, ended ? 100 : -1)
            if ready < 0, errno != EINTR {
                return
            }
            guard ready > 0 else {
                continue
            }

            if entries[0].revents & Int16(POLLIN | POLLHUP | POLLERR) != 0, !ended {
                switch Descriptor.read(network, into: &buffer) {
                case .bytes(let count):
                    let received = opened(Array(buffer[..<count]))
                    received.content.forEach { toInner.append($0) }
                    networkEnded = received.isBroken
                case .wouldBlock:
                    break
                case .closed, .failed:
                    networkEnded = true
                }
            }
            if entries[1].revents & Int16(POLLIN | POLLHUP | POLLERR) != 0, !ended {
                switch Descriptor.read(inner, into: &buffer) {
                case .bytes(let count):
                    if let bytes = sealed(Array(buffer[..<count])) {
                        toNetwork.append(bytes)
                    } else {
                        innerEnded = true
                    }
                case .wouldBlock:
                    break
                case .closed, .failed:
                    innerEnded = true
                }
            }

            if !toNetwork.isEmpty, toNetwork.write(to: network) == .failed {
                networkEnded = true
            }
            if !toInner.isEmpty, toInner.write(to: inner) == .failed {
                innerEnded = true
            }
        }
    }

    // A socket with nothing to read or to write now is left out of poll. A closed side could
    // otherwise wake poll again and again.
    private static func entry(_ descriptor: Int32, read: Bool, write: Bool) -> pollfd {
        let events = Int16(read ? POLLIN : 0) | Int16(write ? POLLOUT : 0)
        return pollfd(fd: events == 0 ? -1 : descriptor, events: events, revents: 0)
    }
}
