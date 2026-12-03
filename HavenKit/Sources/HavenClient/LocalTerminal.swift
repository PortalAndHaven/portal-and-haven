import CHavenSystem
import Darwin
import HavenCore
import HavenWire

// The terminal that `haven attach` runs in.
package struct LocalTerminal {
    package let input: Int32
    package let output: Int32

    private var savedAttributes: termios?

    package init(input: Int32 = STDIN_FILENO, output: Int32 = STDOUT_FILENO) {
        self.input = input
        self.output = output
    }

    package var isTerminal: Bool {
        isatty(input) == 1 && isatty(output) == 1
    }

    package func size() -> TerminalSize {
        var columns: UInt16 = 0
        var rows: UInt16 = 0
        var width: UInt16 = 0
        var height: UInt16 = 0
        guard haven_get_window_size(output, &columns, &rows, &width, &height) == 0, columns > 0, rows > 0 else {
            return .fallback
        }
        return TerminalSize(columns: columns, rows: rows, cellWidth: width / columns, cellHeight: height / rows)
    }

    // In raw mode each key goes to the session at once and without a change. The terminal does
    // not echo it and does not turn Ctrl+C into a signal for this tool.
    package mutating func enterRawMode() throws {
        var attributes = termios()
        guard tcgetattr(input, &attributes) == 0 else {
            throw SystemError("tcgetattr")
        }
        savedAttributes = attributes

        cfmakeraw(&attributes)
        guard tcsetattr(input, TCSANOW, &attributes) == 0 else {
            throw SystemError("tcsetattr")
        }
    }

    package mutating func restore() {
        guard var attributes = savedAttributes else {
            return
        }
        tcsetattr(input, TCSANOW, &attributes)
        savedAttributes = nil
    }

    // Asks the terminal where the cursor is. The terminal must be in raw mode. A terminal that does
    // not answer in time gives nil. `typed` has the other bytes that arrived, so no key gets lost.
    package func askCursorPosition(waitMilliseconds: Int32 = 200) -> (report: CursorReport?, typed: [UInt8]) {
        write(CursorReport.question)

        var received: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 1024)
        let deadline = ContinuousClock.now + .milliseconds(Int(waitMilliseconds))
        while ContinuousClock.now < deadline {
            guard Descriptor.waitUntilReadable(input, milliseconds: 20) else {
                continue
            }
            guard case .bytes(let count) = Descriptor.read(input, into: &buffer) else {
                break
            }
            received += buffer[..<count]
            if let report = CursorReport.find(in: received) {
                return (report, report.otherBytes)
            }
        }
        return (nil, received)
    }

    package func write(_ bytes: [UInt8]) {
        try? Descriptor.writeAll(output, bytes)
    }

    package func write(_ text: String) {
        write(Array(text.utf8))
    }
}
