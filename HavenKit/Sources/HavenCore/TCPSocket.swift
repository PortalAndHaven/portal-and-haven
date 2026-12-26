import Darwin

package enum TCPSocketError: Error, Equatable, CustomStringConvertible {
    case notPrivate(NetworkAddress)
    case timeout

    package var description: String {
        switch self {
        case .notPrivate(let address): "The address \(address) is not a private address. Haven does not listen on it."
        case .timeout: "The other side did not answer in time."
        }
    }
}

// The sockets of a connection over a network. Haven listens only on a private address or on the
// Mac itself. So the public internet cannot reach it.
package enum TCPSocket {
    package static func listen(on address: NetworkAddress, port: UInt16, backlog: Int32 = 16) throws -> Int32 {
        guard address.isPrivate || address.isLoopback else {
            throw TCPSocketError.notPrivate(address)
        }

        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw SystemError("socket")
        }

        do {
            try Descriptor.setCloseOnExec(fd)
            try Descriptor.setNonBlocking(fd)
            // After a restart of the daemon, the port must work at once.
            set(SO_REUSEADDR, on: fd)
            // Each socket that comes from this one starts with the setting of this one.
            set(SO_NOSIGPIPE, on: fd)

            var socketAddress = socketAddress(address, port: port)
            let bound = withUnsafePointer(to: &socketAddress) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            guard bound == 0 else {
                throw SystemError("bind")
            }
            guard Darwin.listen(fd, backlog) == 0 else {
                throw SystemError("listen")
            }
            return fd
        } catch {
            Descriptor.close(fd)
            throw error
        }
    }

    // The port of a socket that listens. With port 0, macOS chooses a free port.
    package static func port(of fd: Int32) throws -> UInt16 {
        var socketAddress = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let result = withUnsafeMutablePointer(to: &socketAddress) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &length)
            }
        }
        guard result == 0 else {
            throw SystemError("getsockname")
        }
        return UInt16(bigEndian: socketAddress.sin_port)
    }

    // Returns nil when no client waits.
    package static func accept(_ listener: Int32) throws -> (descriptor: Int32, peer: NetworkAddress)? {
        while true {
            var socketAddress = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let fd = withUnsafeMutablePointer(to: &socketAddress) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.accept(listener, $0, &length)
                }
            }
            if fd >= 0 {
                do {
                    try Descriptor.setCloseOnExec(fd)
                    try Descriptor.setNonBlocking(fd)
                } catch {
                    Descriptor.close(fd)
                    throw error
                }
                prepare(fd, .ofHaven)
                return (fd, NetworkAddress(value: UInt32(bigEndian: socketAddress.sin_addr.s_addr)))
            }
            if errno == EINTR {
                continue
            }
            if errno == EAGAIN || errno == EWOULDBLOCK || errno == ECONNABORTED {
                return nil
            }
            throw SystemError("accept")
        }
    }

    // Gives a socket that waits at a read and at a write. The time limit is only for the connect.
    package static func connect(to address: NetworkAddress, port: UInt16, milliseconds: Int32) throws -> Int32 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw SystemError("socket")
        }

        do {
            try Descriptor.setCloseOnExec(fd)
            let flags = fcntl(fd, F_GETFL)
            try Descriptor.setNonBlocking(fd)
            set(SO_NOSIGPIPE, on: fd)

            var socketAddress = socketAddress(address, port: port)
            let connected = withUnsafePointer(to: &socketAddress) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            if connected != 0 {
                guard errno == EINPROGRESS else {
                    throw SystemError("connect")
                }
                try waitForConnect(fd, milliseconds: milliseconds)
            }

            guard fcntl(fd, F_SETFL, flags) >= 0 else {
                throw SystemError("fcntl")
            }
            prepare(fd, .ofPortal)
            return fd
        } catch {
            Descriptor.close(fd)
            throw error
        }
    }

    private static func waitForConnect(_ fd: Int32, milliseconds: Int32) throws {
        var entry = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        var ready: Int32
        repeat {
            ready = poll(&entry, 1, milliseconds)
        } while ready < 0 && errno == EINTR
        guard ready > 0 else {
            throw TCPSocketError.timeout
        }

        var code: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &code, &length) == 0 else {
            throw SystemError("getsockopt")
        }
        guard code == 0 else {
            throw SystemError("connect", code: code)
        }
    }

    // A write to a socket that the other side closed must give an error, not end the process.
    // macOS refuses that setting on a socket whose other side already closed. So a socket also
    // gets it before it has a connection: before the connect, and on the socket that listens. A
    // key of the user must leave at once. So the socket does not collect small writes. A device
    // can go away without a close, for example in a tunnel. Then macOS must find that out.
    private static func prepare(_ fd: Int32, _ check: SilenceCheck) {
        set(SO_NOSIGPIPE, on: fd)
        set(SO_KEEPALIVE, on: fd)
        set(TCP_NODELAY, level: IPPROTO_TCP, on: fd)
        set(TCP_KEEPALIVE, to: check.secondsOfSilence, level: IPPROTO_TCP, on: fd)
        set(TCP_KEEPINTVL, to: check.secondsBetweenQuestions, level: IPPROTO_TCP, on: fd)
        set(TCP_KEEPCNT, to: check.questions, level: IPPROTO_TCP, on: fd)
    }

    // The system asks a silent other side if it is still there. Without an answer to each question,
    // the connection is lost.
    private struct SilenceCheck {
        let secondsOfSilence: Int32
        let secondsBetweenQuestions: Int32
        let questions: Int32

        // The user looks at a session and waits. The Mac can have a new address, so a lost
        // connection must show soon: after about 13 seconds.
        static let ofPortal = SilenceCheck(secondsOfSilence: 5, secondsBetweenQuestions: 2, questions: 4)
        // An iPhone that the user locks for a moment gives no answer. It keeps its connection for
        // about a minute.
        static let ofHaven = SilenceCheck(secondsOfSilence: 30, secondsBetweenQuestions: 10, questions: 3)
    }

    private static func set(_ option: Int32, to value: Int32 = 1, level: Int32 = SOL_SOCKET, on fd: Int32) {
        var value = value
        setsockopt(fd, level, option, &value, socklen_t(MemoryLayout<Int32>.size))
    }

    private static func socketAddress(_ address: NetworkAddress, port: UInt16) -> sockaddr_in {
        var socketAddress = sockaddr_in()
        socketAddress.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        socketAddress.sin_family = sa_family_t(AF_INET)
        socketAddress.sin_port = port.bigEndian
        socketAddress.sin_addr = address.socketAddress
        return socketAddress
    }
}
