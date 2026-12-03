import CHavenSystem
import Darwin

// Signals arrive as bytes on a pipe. So an event loop reads them with poll, the same as other input.
package enum Signals {
    package static func pipe() throws -> Int32 {
        let fd = haven_signal_pipe()
        guard fd >= 0 else {
            throw SystemError("pipe")
        }
        return fd
    }

    package static func watch(_ signal: Int32) throws {
        let code = haven_signal_watch(signal)
        guard code == 0 else {
            throw SystemError("sigaction", code: code)
        }
    }

    package static func ignore(_ signal: Int32) {
        _ = haven_signal_ignore(signal)
    }

    package static func received(on fd: Int32) -> [Int32] {
        var signals: [Int32] = []
        var buffer = [UInt8](repeating: 0, count: 64)
        while case .bytes(let count) = Descriptor.read(fd, into: &buffer) {
            signals += buffer[..<count].map { Int32($0) }
        }
        return signals
    }
}
