import Darwin
import Foundation

// The log of one keeper. It holds events only, and never a byte from the session.
package final class EventLog {
    private let fd: Int32

    package init(url: URL) {
        fd = open(url.path(percentEncoded: false), O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0o600)
    }

    package init(fd: Int32) {
        self.fd = fd
    }

    deinit {
        Descriptor.close(fd)
    }

    package func write(_ message: String) {
        guard fd >= 0 else {
            return
        }
        let line = "\(Self.timestamp()) \(message)\n"
        try? Descriptor.writeAll(fd, Array(line.utf8))
    }

    private static func timestamp() -> String {
        Date.now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true))
    }
}
