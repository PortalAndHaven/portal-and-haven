import Darwin
import Foundation
import Synchronization

// An update of Haven replaces the file of the haven tool while an agent uses its MCP server. The
// old process can then not talk to the new Haven. So before each request, the server looks at its
// file. When a new file is there, the new build takes the place of this process. The input and the
// output stay open, so the agent keeps its connection.
package final class MCPRestart: Sendable {
    // The input that the build before this one read and did not handle, after the id of its process. A
    // new build has the same id, because it takes the place of that process. So a different program that
    // sets this variable for a new server does not know the id.
    package static let variable = "HAVEN_MCP_INPUT"

    package struct Unread: Equatable, Sendable {
        package var bytes = Data()
        // False for a variable with no id, which a build of before 0.6.1 sets, and with a wrong id.
        package var isOfThisProcess = true
    }

    struct File: Equatable, Sendable {
        let device: Int32
        let number: UInt64
        let changedAt: Int
        let changedAtNanoseconds: Int

        init?(path: String) {
            var info = stat()
            guard stat(path, &info) == 0 else {
                return nil
            }
            device = info.st_dev
            number = info.st_ino
            changedAt = info.st_mtimespec.tv_sec
            changedAtNanoseconds = info.st_mtimespec.tv_nsec
        }
    }

    private let path: String
    private let start: @Sendable (_ path: String, _ unread: Data) -> Void
    // The file of this process. A new file that did not start takes its place, so it gets no
    // second try.
    private let known: Mutex<File>

    // Nil when the program does not know its file.
    package convenience init?() {
        guard let path = Bundle.main.executableURL?.resolvingSymlinksInPath().path(percentEncoded: false) else {
            return nil
        }
        self.init(path: path, start: Self.becomeTheNewBuild)
    }

    init?(path: String, start: @escaping @Sendable (_ path: String, _ unread: Data) -> Void) {
        guard let file = File(path: path) else {
            return nil
        }
        self.path = path
        self.start = start
        known = Mutex(file)
    }

    // An update can move the old app away before it puts the new one in place. A file that is
    // gone is no new build.
    var isNeeded: Bool {
        guard let file = File(path: path) else {
            return false
        }
        return known.withLock { $0 != file }
    }

    // Returns only when the new build did not start.
    func run(unread: Data) {
        let file = File(path: path)
        start(path, unread)
        if let file {
            known.withLock { $0 = file }
        }
    }

    package static func unreadInput(environment: [String: String] = ProcessInfo.processInfo.environment, process: Int32 = getpid()) -> Unread {
        guard let value = environment[variable] else {
            return Unread()
        }
        let parts = value.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        let bytes = parts.last.flatMap { Data(base64Encoded: String($0)) } ?? Data()
        return Unread(bytes: bytes, isOfThisProcess: parts.count == 2 && parts[0] == String(process))
    }

    static func value(for unread: Data, process: Int32 = getpid()) -> String {
        "\(process):\(unread.base64EncodedString())"
    }

    private static func becomeTheNewBuild(at path: String, unread: Data) {
        var environment = ProcessInfo.processInfo.environment
        environment[variable] = value(for: unread)

        let arguments = CommandLine.arguments.map { strdup($0) } + [nil]
        let variables = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        execve(path, arguments, variables)
        (arguments + variables).forEach { free($0) }
    }
}
