import Darwin
import Foundation
import HavenCore

// Runs a command in the login shell of the user, as Haven starts a session. So the command finds
// the programs, the aliases and the functions of a new terminal window. A program that launchd
// starts has almost no PATH of its own.
public struct LoginShell: Sendable {
    struct Result: Equatable, Sendable {
        // Nil when the command did not start, did not end in its time or ended by a signal.
        let status: Int32?
        // What the command and the start files of the shell wrote. It can have a password of the user, so the
        // log keeps it private.
        let output: String

        var statusText: String {
            status.map { "The status was \($0)." } ?? "There was no status."
        }
    }

    private static let shellsWithTheLanguageOfSh: Set = ["sh", "bash", "zsh", "dash", "ksh"]

    private let shell: String
    private let environment: [String: String]

    public init(shell: String? = nil, environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.shell = shell ?? UserShell.path() ?? UserShell.fallback
        self.environment = environment
    }

    func run(_ command: String, timeout: TimeInterval) async -> Result {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: runAndWait(command, timeout: timeout))
            }
        }
    }

    // A path as one word of a shell command.
    static func quoted(_ text: String) -> String {
        "'\(text.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    private func runAndWait(_ command: String, timeout: TimeInterval) -> Result {
        var ends: [Int32] = [-1, -1]
        guard pipe(&ends) == 0 else {
            return Result(status: nil, output: String(cString: strerror(errno)))
        }
        let (reader, writer) = (ends[0], ends[1])

        var started: pid_t = 0
        let error = start(command, output: writer, process: &started)
        close(writer)
        guard error == 0 else {
            close(reader)
            return Result(status: nil, output: String(cString: strerror(error)))
        }
        let process = started

        // A command that writes more than a pipe holds waits for a reader. The reader closes
        // the pipe at its end, which can be later than the end of this function.
        let output = Output()
        DispatchQueue.global(qos: .userInitiated).async {
            output.read(from: reader)
            close(reader)
        }
        let end = End()
        DispatchQueue.global(qos: .userInitiated).async {
            end.wait(for: process)
        }

        guard let status = end.status(waiting: timeout) else {
            // A program that the command started would stay behind and change the tool later.
            // An interactive shell gives each program its own process group. So the session of
            // the shell tells which programs belong to the command.
            for member in Self.processes(inTheSessionOf: process) {
                kill(member, SIGKILL)
            }
            _ = end.status(waiting: .infinity)
            return Result(status: nil, output: output.text())
        }
        return Result(status: status, output: output.text())
    }

    private static func processes(inTheSessionOf leader: pid_t) -> [pid_t] {
        var processes = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = proc_listallpids(&processes, Int32(processes.count * MemoryLayout<pid_t>.size))
        return processes.prefix(Int(max(count, 0))).filter { $0 > 0 && getsid($0) == leader }
    }

    // Starts the shell in a session of its own, with no terminal. An interactive shell that
    // shares a terminal with its parent can stop itself until it has that terminal. The shell
    // is the leader of the session.
    private func start(_ command: String, output: Int32, process: inout pid_t) -> Int32 {
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, output, STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&actions, output, STDERR_FILENO)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))

        // The commands of an adapter are in the language of sh. A shell with a different
        // language, such as fish, starts sh for them. The login shell still gives its PATH.
        let line = Self.shellsWithTheLanguageOfSh.contains(URL(filePath: shell).lastPathComponent)
            ? command
            : "exec /bin/sh -c \(Self.quoted(command))"
        let arguments = [shell, "-l", "-i", "-c", line].map { strdup($0) } + [nil]
        let variables = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            arguments.forEach { free($0) }
            variables.forEach { free($0) }
        }
        return ProcessStarts.withLock {
            posix_spawn(&process, shell, &actions, &attributes, arguments, variables)
        }
    }

    private final class Output: @unchecked Sendable {
        // The pipe closes when the shell and each program that it started are gone. A program
        // that stays behind keeps it open. So the wait for the last bytes has a limit.
        private static let longestWait: TimeInterval = 2

        private let lock = NSLock()
        private let isComplete = DispatchSemaphore(value: 0)
        private var data = Data()

        func read(from descriptor: Int32) {
            var buffer = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = Darwin.read(descriptor, &buffer, buffer.count)
                if count > 0 {
                    lock.withLock { data.append(contentsOf: buffer[..<count]) }
                } else if count == 0 || errno != EINTR {
                    break
                }
            }
            isComplete.signal()
        }

        func text() -> String {
            _ = isComplete.wait(timeout: .now() + Self.longestWait)
            return lock.withLock { String(decoding: data, as: UTF8.self) }
        }
    }

    private final class End: @unchecked Sendable {
        private let hasEnded = DispatchSemaphore(value: 0)
        private var status: Int32?

        func wait(for process: pid_t) {
            var raw: Int32 = 0
            while waitpid(process, &raw, 0) == -1, errno == EINTR {}
            // The low seven bits are zero for a program that ended by itself. The next byte is
            // its status.
            status = raw & 0x7F == 0 ? (raw >> 8) & 0xFF : nil
            hasEnded.signal()
        }

        // Nil when the program did not end in this time. After a signal, the status is nil too.
        // So a caller that asks one more time gets nil at once.
        func status(waiting seconds: TimeInterval) -> Int32? {
            let limit: DispatchTime = seconds.isFinite ? .now() + seconds : .distantFuture
            guard hasEnded.wait(timeout: limit) == .success else {
                return nil
            }
            hasEnded.signal()
            return status
        }
    }
}
