import Darwin
import Foundation

package enum UnixSocketError: Error, Equatable, CustomStringConvertible {
    case pathTooLong(String)

    package var description: String {
        switch self {
        case .pathTooLong(let path): "The socket path \(path) is longer than the 103 bytes that macOS permits."
        }
    }
}

// One process at the other end of a socket, by the token that macOS gives it.
package struct PeerProcess: Hashable, Sendable {
    let token: [UInt32]
}

package enum UnixSocket {
    // A Unix socket path has room for 104 bytes with the end byte.
    package static let maximumPathLength = 103

    package static func listen(at url: URL, backlog: Int32 = 16) throws -> Int32 {
        let path = url.path(percentEncoded: false)
        _ = try address(of: path)

        // A socket refuses each connection between bind and listen. A client takes a socket that
        // refuses as the rest of a dead program and removes the file. So the socket starts under
        // a different name of the same length and gets its real name when it listens.
        let firstName = "." + String(url.lastPathComponent.dropLast())
        let firstPath = url.deletingLastPathComponent().appending(path: firstName, directoryHint: .notDirectory).path(percentEncoded: false)
        var address = try address(of: firstPath)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw SystemError("socket")
        }

        do {
            try Descriptor.setCloseOnExec(fd)
            try Descriptor.setNonBlocking(fd)
            // Each socket that comes from this one starts with the setting of this one.
            disableSigpipe(fd)
            unlink(firstPath)

            let bound = withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            guard bound == 0 else {
                throw SystemError("bind")
            }
            // Only the user may connect. The folder of the socket is closed for others too, so
            // nobody else can connect in the moment between bind and chmod.
            guard chmod(firstPath, 0o600) == 0 else {
                throw SystemError("chmod")
            }
            guard Darwin.listen(fd, backlog) == 0 else {
                throw SystemError("listen")
            }
            guard rename(firstPath, path) == 0 else {
                throw SystemError("rename")
            }
            return fd
        } catch {
            unlink(firstPath)
            Descriptor.close(fd)
            throw error
        }
    }

    package static func connect(to url: URL) throws -> Int32 {
        var address = try address(of: url.path(percentEncoded: false))

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw SystemError("socket")
        }

        do {
            try Descriptor.setCloseOnExec(fd)
            disableSigpipe(fd)
            let connected = withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            guard connected == 0 else {
                throw SystemError("connect")
            }
            return fd
        } catch {
            Descriptor.close(fd)
            throw error
        }
    }

    // Returns nil when no client waits.
    package static func accept(_ listener: Int32) throws -> Int32? {
        while true {
            let fd = Darwin.accept(listener, nil, nil)
            if fd >= 0 {
                do {
                    try Descriptor.setCloseOnExec(fd)
                    try Descriptor.setNonBlocking(fd)
                } catch {
                    Descriptor.close(fd)
                    throw error
                }
                disableSigpipe(fd)
                return fd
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

    package static func peerIsCurrentUser(_ fd: Int32) -> Bool {
        var user: uid_t = 0
        var group: gid_t = 0
        guard getpeereid(fd, &user, &group) == 0 else {
            return false
        }
        return user == getuid()
    }

    // The process at the other end of the socket. macOS gives each process its own token. A
    // process id alone is not enough, because a new process can get the id of an old one.
    package static func peerProcess(_ fd: Int32) -> PeerProcess? {
        var token = audit_token_t()
        var length = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &length) == 0 else {
            return nil
        }
        return PeerProcess(token: withUnsafeBytes(of: &token) { Array($0.bindMemory(to: UInt32.self)) })
    }

    // Only to compare with a process that this program knows, such as its parent. For access, use
    // `peerProcess`.
    package static func peerProcessID(_ fd: Int32) -> pid_t? {
        var process: pid_t = 0
        var length = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &process, &length) == 0 else {
            return nil
        }
        return process
    }

    // Two connected sockets in this process. What goes into one comes out of the other.
    package static func pair() throws -> (Int32, Int32) {
        var ends: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0 else {
            throw SystemError("socketpair")
        }
        do {
            for end in ends {
                try Descriptor.setCloseOnExec(end)
                disableSigpipe(end)
            }
            return (ends[0], ends[1])
        } catch {
            Descriptor.close(ends[0])
            Descriptor.close(ends[1])
            throw error
        }
    }

    // A write to a socket that the other side closed must give an error, not end the process.
    //
    // macOS refuses this setting on a socket whose other side already closed. So a socket gets
    // it before it has a connection: before the connect, and on the socket that listens.
    private static func disableSigpipe(_ fd: Int32) {
        var enabled: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
    }

    private static func address(of path: String) throws -> sockaddr_un {
        guard path.utf8.count <= maximumPathLength else {
            throw UnixSocketError.pathTooLong(path)
        }

        var address = sockaddr_un()
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: path.utf8)
        }
        return address
    }
}
