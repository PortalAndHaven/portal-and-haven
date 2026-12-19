// Only Haven on a Mac asks this. An iPhone or an iPad cannot start the process of the check.
#if os(macOS)
import Darwin
import Foundation

// Tells if this program can open each file on the Mac. macOS calls this Full Disk Access.
//
// A new process reads one byte of a file that macOS gives only with that access. A session is a
// new process too. So the answer is what a new session gets. The answer also does not depend on
// what this process got from macOS at an earlier moment.
public enum FileAccess {
    static let protectedFiles = [
        "/Library/Application Support/com.apple.TCC/TCC.db",
        "\(NSHomeDirectory())/Library/Application Support/com.apple.TCC/TCC.db",
    ]

    private static let reader = "/bin/dd"
    // The daemon does nothing else while it waits. The reader needs some milliseconds.
    private static let longestWait: Int32 = 500
    private static let collectTries = 100
    private static let collectPause: useconds_t = 2000

    public static func canOpenAllFiles() -> Bool {
        protectedFiles.contains(where: canRead)
    }

    static func canRead(_ file: String) -> Bool {
        var output: [Int32] = [-1, -1]
        guard pipe(&output) == 0 else {
            return false
        }
        defer { Descriptor.close(output[0]) }

        let process = spawnReader(of: file, output: output[1])
        Descriptor.close(output[1])
        guard let process else {
            return false
        }

        var byte: [UInt8] = [0]
        let gotAnAnswer = Descriptor.waitUntilReadable(output[0], milliseconds: longestWait)
        if !gotAnAnswer {
            kill(process, SIGKILL)
        }
        var readOneByte = false
        if gotAnAnswer, case .bytes(let count) = Descriptor.read(output[0], into: &byte) {
            readOneByte = count == 1
        }

        collect(process)
        return readOneByte
    }

    // Takes the ended reader out of the process list of macOS. The reader ends directly after it
    // closed the pipe. So the wait is short.
    //
    // This never waits without a limit. A program that ignores the end of its child processes, as
    // the daemon does, would wait until each of its child processes ended. The keeper of a
    // session is such a child process. It runs for days.
    private static func collect(_ process: pid_t) {
        var status: Int32 = 0
        for _ in 0..<collectTries {
            guard waitpid(process, &status, WNOHANG) == 0 else {
                return
            }
            usleep(collectPause)
        }
    }

    // The reader gets no open file of this process, except the pipe for its one byte.
    private static func spawnReader(of file: String, output: Int32) -> pid_t? {
        var fileActions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&fileActions)
        defer { posix_spawn_file_actions_destroy(&fileActions) }
        posix_spawn_file_actions_addopen(&fileActions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&fileActions, output, STDOUT_FILENO)
        posix_spawn_file_actions_addopen(&fileActions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }

        var defaultSignals = sigset_t()
        sigfillset(&defaultSignals)
        sigdelset(&defaultSignals, SIGKILL)
        sigdelset(&defaultSignals, SIGSTOP)
        posix_spawnattr_setsigdefault(&attributes, &defaultSignals)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF))

        let arguments = [reader, "if=\(file)", "bs=1", "count=1"].map { strdup($0) } + [nil]
        defer { arguments.forEach { free($0) } }
        let environment: [UnsafeMutablePointer<CChar>?] = [nil]

        var process: pid_t = 0
        let code = ProcessStarts.withLock {
            posix_spawn(&process, reader, &fileActions, &attributes, arguments, environment)
        }
        guard code == 0 else {
            return nil
        }
        return process
    }
}
#endif
