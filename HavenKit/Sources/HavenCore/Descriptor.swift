import Darwin

package enum ReadResult: Equatable {
    case bytes(Int)
    case wouldBlock
    case closed
    case failed(Int32)
}

package enum WriteResult: Equatable {
    case wrote(Int)
    case wouldBlock
    case failed(Int32)
}

package enum Descriptor {
    package static func setNonBlocking(_ fd: Int32) throws {
        let flags = fcntl(fd, F_GETFL)
        guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) >= 0 else {
            throw SystemError("fcntl")
        }
    }

    package static func setCloseOnExec(_ fd: Int32) throws {
        let flags = fcntl(fd, F_GETFD)
        guard flags >= 0, fcntl(fd, F_SETFD, flags | FD_CLOEXEC) >= 0 else {
            throw SystemError("fcntl")
        }
    }

    package static func read(_ fd: Int32, into buffer: inout [UInt8]) -> ReadResult {
        while true {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if count > 0 {
                return .bytes(count)
            }
            if count == 0 {
                return .closed
            }
            if errno == EINTR {
                continue
            }
            if errno == EAGAIN || errno == EWOULDBLOCK {
                return .wouldBlock
            }
            return .failed(errno)
        }
    }

    package static func write(_ fd: Int32, _ bytes: UnsafeRawBufferPointer) -> WriteResult {
        while true {
            let count = Darwin.write(fd, bytes.baseAddress, bytes.count)
            if count >= 0 {
                return .wrote(count)
            }
            if errno == EINTR {
                continue
            }
            if errno == EAGAIN || errno == EWOULDBLOCK {
                return .wouldBlock
            }
            return .failed(errno)
        }
    }

    // Writes everything, also to a descriptor that is non-blocking. It waits when the other side is slow.
    package static func writeAll(_ fd: Int32, _ bytes: [UInt8]) throws {
        try bytes.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let rest = UnsafeRawBufferPointer(rebasing: buffer[offset...])
                switch write(fd, rest) {
                case .wrote(let count):
                    offset += count
                case .wouldBlock:
                    waitUntilWritable(fd)
                case .failed(let code):
                    throw SystemError("write", code: code)
                }
            }
        }
    }

    package static func waitUntilWritable(_ fd: Int32) {
        var entry = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        _ = poll(&entry, 1, -1)
    }

    // Returns false when the time is over before there is something to read.
    @discardableResult
    package static func waitUntilReadable(_ fd: Int32, milliseconds: Int32 = -1) -> Bool {
        var entry = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        return poll(&entry, 1, milliseconds) > 0
    }

    package static func close(_ fd: Int32) {
        if fd >= 0 {
            _ = Darwin.close(fd)
        }
    }
}
