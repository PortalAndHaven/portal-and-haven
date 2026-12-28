#if os(macOS)
import Darwin
import Foundation

// The file of a session in the run folder. A keeper that listens on a socket has that socket there. A
// keeper that offers its session to havend has a normal file there, with its process id.
package enum KeeperMark: Equatable {
    case none
    case socket
    case process(pid_t)
    // Not a file of a keeper.
    case unknown

    private static let programName = "haven-keeper"
    private static let mostBytes = 16

    // Any program of the user can put something here. So this reads only a small normal file. A named
    // pipe or a device would keep havend waiting.
    package init(at url: URL) {
        let path = url.path(percentEncoded: false)
        var info = stat()
        guard lstat(path, &info) == 0 else {
            self = .none
            return
        }
        guard info.st_mode & S_IFMT != S_IFSOCK else {
            self = .socket
            return
        }
        let descriptor = Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else {
            self = .unknown
            return
        }
        defer { Descriptor.close(descriptor) }

        var bytes = [UInt8](repeating: 0, count: Self.mostBytes)
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              case .bytes(let count) = Descriptor.read(descriptor, into: &bytes),
              let process = pid_t(String(decoding: bytes[..<count], as: UTF8.self)), process > 1 else {
            self = .unknown
            return
        }
        self = .process(process)
    }

    package static func write(_ process: pid_t = getpid(), to url: URL) throws {
        try Data(String(process).utf8).write(to: url, options: .atomic)
        guard chmod(url.path(percentEncoded: false), 0o600) == 0 else {
            throw SystemError("chmod")
        }
    }

    // The file of a different keeper stays.
    package static func remove(at url: URL) {
        if KeeperMark(at: url) == .process(getpid()) {
            unlink(url.path(percentEncoded: false))
        }
    }

    // False when the keeper of this file is gone.
    package func canHaveAKeeper(nameOf: (pid_t) -> String? = ProcessName.of) -> Bool {
        switch self {
        case .none, .unknown: false
        case .socket: true
        case .process(let process): nameOf(process) == Self.programName
        }
    }
}

package enum ProcessName {
    package static func of(_ process: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: Int(2 * MAXCOMLEN + 1))
        let length = proc_name(process, &buffer, UInt32(buffer.count))
        guard length > 0 else {
            return nil
        }
        return String(decoding: buffer[..<Int(length)], as: UTF8.self)
    }
}
#endif
