import Darwin
import HavenCore

// A havend that still runs after an update replaced the files of Haven. macOS says then that its
// signature is not valid, so this keeper refuses it. A havend of before 0.6.2 does not stop by itself
// after an update. It stops here, and macOS starts the new one.
//
// A keeper does this one time. When this keeper also refuses the next havend, a new start does not help.
struct OlderHavend {
    private static let name = "havend"

    private var hasStoppedOne = false

    // The end of a program of the same user gives nothing to a program that only has this name.
    mutating func stop(at descriptor: Int32, nameOf: (pid_t) -> String? = Self.name(of:), end: (pid_t) -> Bool = { kill($0, SIGTERM) == 0 }) -> Bool {
        guard !hasStoppedOne, let process = UnixSocket.peerProcessID(descriptor), process > 1, nameOf(process) == Self.name else {
            return false
        }
        hasStoppedOne = end(process)
        return hasStoppedOne
    }

    static func name(of process: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: Int(2 * MAXCOMLEN + 1))
        let length = proc_name(process, &buffer, UInt32(buffer.count))
        guard length > 0 else {
            return nil
        }
        return String(decoding: buffer[..<Int(length)], as: UTF8.self)
    }
}
