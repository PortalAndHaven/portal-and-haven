import CHavenSystem
import Darwin
import HavenCore
import HavenWire

// The pseudo-terminal of a session and the program that runs on it.
final class ProgramTerminal {
    let processID: pid_t

    private var master: Int32
    private var pendingInput: [UInt8] = []
    private var pendingOffset = 0
    // True from the first key or other input for the program. The terminal shows a key before
    // the program reads it, so output after that can come from the terminal itself.
    private(set) var gotInput = false

    private static let startAttempts = 3

    private init(master: Int32, processID: pid_t) {
        self.master = master
        self.processID = processID
    }

    deinit {
        Descriptor.close(master)
    }

    static func start(_ command: ProgramCommand, environment: [String: String], workingDirectory: String, size: TerminalSize) throws -> ProgramTerminal {
        let arguments = cStrings(command.arguments)
        let variables = cStrings(environment.map { "\($0.key)=\($0.value)" })
        defer {
            arguments.forEach { free($0) }
            variables.forEach { free($0) }
        }

        var master: Int32 = -1
        var processID: pid_t = 0
        var code: Int32 = 0

        // A real error code of macOS is positive. Under load, a start once failed with the code -6,
        // and the next start of the same program worked. So a negative code gets a new try.
        for _ in 0..<Self.startAttempts {
            code = haven_spawn_on_pty(
                command.executable,
                arguments,
                variables,
                workingDirectory,
                size.columns,
                size.rows,
                size.widthInPixels,
                size.heightInPixels,
                &master,
                &processID
            )
            if code >= 0 {
                break
            }
        }
        guard code == 0 else {
            throw KeeperError.cannotStartProgram(command.executable, code)
        }
        return ProgramTerminal(master: master, processID: processID)
    }

    // The descriptor for poll. It is -1 after the program closed its side, and poll skips that value.
    var descriptor: Int32 { master }

    var isOpen: Bool { master >= 0 }

    var hasPendingInput: Bool { pendingOffset < pendingInput.count }

    func read(into buffer: inout [UInt8]) -> ReadResult {
        guard isOpen else {
            return .closed
        }
        return Descriptor.read(master, into: &buffer)
    }

    func queueInput(_ bytes: [UInt8]) {
        guard isOpen, !bytes.isEmpty else {
            return
        }
        gotInput = true
        pendingInput.append(contentsOf: bytes)
        writePendingInput()
    }

    func writePendingInput() {
        while isOpen, hasPendingInput {
            let result = pendingInput.withUnsafeBytes { buffer in
                Descriptor.write(master, UnsafeRawBufferPointer(rebasing: buffer[pendingOffset...]))
            }
            switch result {
            case .wrote(let count):
                pendingOffset += count
            case .wouldBlock:
                return
            case .failed:
                closeMaster()
            }
        }
        pendingInput.removeAll(keepingCapacity: true)
        pendingOffset = 0
    }

    // The kernel sends SIGWINCH to the program after this call.
    func resize(_ size: TerminalSize) {
        guard isOpen else {
            return
        }
        _ = haven_set_window_size(master, size.columns, size.rows, size.widthInPixels, size.heightInPixels)
    }

    // The process group that reads the keyboard of the terminal now: the program itself, or a
    // program that its shell started. Nil when the terminal is closed or does not tell it.
    var foregroundGroup: Int32? {
        guard isOpen else {
            return nil
        }
        let group = tcgetpgrp(master)
        return group > 0 ? group : nil
    }

    // The program is the leader of its own process group, so the signal goes to the whole group.
    func signal(_ number: Int32) {
        _ = killpg(processID, number)
    }

    func closeMaster() {
        Descriptor.close(master)
        master = -1
        pendingInput.removeAll()
        pendingOffset = 0
    }

    private static func cStrings(_ strings: [String]) -> [UnsafeMutablePointer<CChar>?] {
        strings.map { strdup($0) } + [nil]
    }
}
