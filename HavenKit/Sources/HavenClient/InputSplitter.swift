package enum InputEvent: Equatable, Sendable {
    // What the user typed, pasted or did with the mouse.
    case input([UInt8])
    // An answer of the terminal to a question of the program.
    case reply([UInt8])
    case focus(Bool)
    case detach
}

// Splits the bytes that a terminal sends into what the user did and what the terminal answered.
// The keeper needs the difference when two clients show one session: each terminal answers a
// question of the program, and the program must get one answer.
//
// The bytes themselves do not change. In a case of doubt the bytes count as input.
package struct InputSplitter {
    private static let escape: UInt8 = 0x1B
    private static let detachKey: UInt8 = 0x1C
    private static let pasteEnd = Array("\u{1B}[201~".utf8)
    private static let longestPending = 1024 * 1024

    // Ctrl+\ leaves the session in `haven attach`. Portal has other ways to leave a session, so
    // there the key goes to the program.
    private let takesTheDetachKey: Bool
    private var pending: [UInt8] = []
    private var isInPaste = false

    package init(takesTheDetachKey: Bool = true) {
        self.takesTheDetachKey = takesTheDetachKey
    }

    // How long the caller waits for the rest of an unfinished sequence, in milliseconds. A single
    // Escape byte is probably the Escape key, so that wait is short.
    package var pendingWait: Int32? {
        if pending.isEmpty {
            return nil
        }
        return pending == [Self.escape] ? 25 : 500
    }

    package mutating func feed(_ bytes: [UInt8]) -> [InputEvent] {
        let buffer = pending + bytes
        pending = []

        var events: [InputEvent] = []
        var index = 0
        while index < buffer.count {
            if isInPaste {
                index = readPaste(buffer, from: index, into: &events)
                continue
            }

            let byte = buffer[index]
            if isTheDetachKey(byte) {
                events.append(.detach)
                index += 1
                continue
            }
            if byte != Self.escape {
                let end = buffer[index...].firstIndex { $0 == Self.escape || isTheDetachKey($0) } ?? buffer.count
                append(.input(Array(buffer[index..<end])), to: &events)
                index = end
                continue
            }

            guard let sequence = EscapeSequence.read(buffer, at: index) else {
                pending = Array(buffer[index...])
                break
            }
            let bytes = Array(buffer[index..<index + sequence.length])
            index += sequence.length

            switch sequence.meaning {
            case .input: append(.input(bytes), to: &events)
            case .reply: append(.reply(bytes), to: &events)
            case .focus(let focused): events.append(.focus(focused))
            case .detach where takesTheDetachKey: events.append(.detach)
            case .detach: append(.input(bytes), to: &events)
            case .pasteStart:
                append(.input(bytes), to: &events)
                isInPaste = true
            }
        }

        if pending.count > Self.longestPending {
            events += flush()
        }
        return events
    }

    private func isTheDetachKey(_ byte: UInt8) -> Bool {
        takesTheDetachKey && byte == Self.detachKey
    }

    // The rest of the sequence did not arrive in time. The bytes that wait are input.
    package mutating func flush() -> [InputEvent] {
        guard !pending.isEmpty else {
            return []
        }
        defer { pending = [] }
        return [.input(pending)]
    }

    // A paste can hold any byte, also an Escape or the detach key. Everything up to the end mark is input.
    private mutating func readPaste(_ buffer: [UInt8], from start: Int, into events: inout [InputEvent]) -> Int {
        if let end = firstRange(of: Self.pasteEnd, in: buffer, from: start) {
            append(.input(Array(buffer[start..<end + Self.pasteEnd.count])), to: &events)
            isInPaste = false
            return end + Self.pasteEnd.count
        }

        let kept = lengthOfEndMarkPrefix(atEndOf: buffer, from: start)
        let end = buffer.count - kept
        if end > start {
            append(.input(Array(buffer[start..<end])), to: &events)
        }
        pending = Array(buffer[end...])
        return buffer.count
    }

    private func firstRange(of pattern: [UInt8], in buffer: [UInt8], from start: Int) -> Int? {
        guard buffer.count - start >= pattern.count else {
            return nil
        }
        for index in start...(buffer.count - pattern.count) where buffer[index] == pattern[0] {
            if Array(buffer[index..<index + pattern.count]) == pattern {
                return index
            }
        }
        return nil
    }

    private func lengthOfEndMarkPrefix(atEndOf buffer: [UInt8], from start: Int) -> Int {
        let longest = min(Self.pasteEnd.count - 1, buffer.count - start)
        guard longest > 0 else {
            return 0
        }
        for length in stride(from: longest, to: 0, by: -1) {
            if Array(buffer[(buffer.count - length)...]) == Array(Self.pasteEnd[..<length]) {
                return length
            }
        }
        return 0
    }

    private func append(_ event: InputEvent, to events: inout [InputEvent]) {
        if case .input(let bytes) = event, case .input(let previous) = events.last {
            events[events.count - 1] = .input(previous + bytes)
            return
        }
        events.append(event)
    }
}

private struct EscapeSequence {
    enum Meaning {
        case input
        case reply
        case focus(Bool)
        case detach
        case pasteStart
    }

    var length: Int
    var meaning: Meaning

    // Reads the sequence that starts with the Escape byte at `start`. Nil means that a part is missing.
    static func read(_ buffer: [UInt8], at start: Int) -> EscapeSequence? {
        guard start + 1 < buffer.count else {
            return nil
        }

        switch buffer[start + 1] {
        case UInt8(ascii: "["):
            return readControlSequence(buffer, at: start)
        case UInt8(ascii: "]"), UInt8(ascii: "P"), UInt8(ascii: "_"), UInt8(ascii: "^"), UInt8(ascii: "X"):
            return readString(buffer, at: start)
        case UInt8(ascii: "O"):
            return start + 2 < buffer.count ? EscapeSequence(length: 3, meaning: .input) : nil
        case 0x1B:
            return EscapeSequence(length: 1, meaning: .input)
        default:
            return EscapeSequence(length: 2, meaning: .input)
        }
    }

    // ESC [ parameters intermediates final
    private static func readControlSequence(_ buffer: [UInt8], at start: Int) -> EscapeSequence? {
        var index = start + 2
        let parametersStart = index
        while index < buffer.count, (0x30...0x3F).contains(buffer[index]) {
            index += 1
        }
        let parameters = buffer[parametersStart..<index]

        let intermediatesStart = index
        while index < buffer.count, (0x20...0x2F).contains(buffer[index]) {
            index += 1
        }
        let intermediates = buffer[intermediatesStart..<index]

        guard index < buffer.count else {
            return nil
        }
        let final = buffer[index]
        guard (0x40...0x7E).contains(final) else {
            return EscapeSequence(length: index - start, meaning: .input)
        }

        let text = String(decoding: parameters, as: UTF8.self)
        return EscapeSequence(length: index - start + 1, meaning: meaning(of: text, Array(intermediates), final))
    }

    // An operating system command or another string sequence. It ends with BEL or with ESC \.
    // A terminal sends such a sequence only as an answer.
    private static func readString(_ buffer: [UInt8], at start: Int) -> EscapeSequence? {
        var index = start + 2
        while index < buffer.count {
            if buffer[index] == 0x07 {
                return EscapeSequence(length: index - start + 1, meaning: .reply)
            }
            if buffer[index] == 0x1B {
                guard index + 1 < buffer.count else {
                    return nil
                }
                let length = buffer[index + 1] == UInt8(ascii: "\\") ? index - start + 2 : index - start
                return EscapeSequence(length: length, meaning: .reply)
            }
            index += 1
        }
        return nil
    }

    private static func meaning(of parameters: String, _ intermediates: [UInt8], _ final: UInt8) -> Meaning {
        // An answer of a terminal starts with ?, > or =. A key or a mouse event never does.
        if let first = parameters.first, "?>=".contains(first) {
            return .reply
        }

        switch final {
        case UInt8(ascii: "I") where parameters.isEmpty && intermediates.isEmpty:
            return .focus(true)
        case UInt8(ascii: "O") where parameters.isEmpty && intermediates.isEmpty:
            return .focus(false)
        case UInt8(ascii: "~") where parameters == "200":
            return .pasteStart
        case UInt8(ascii: "u"), UInt8(ascii: "~"):
            return isDetachKey(parameters, final) ? .detach : .input
        case UInt8(ascii: "n"), UInt8(ascii: "t"), UInt8(ascii: "c"):
            return .reply
        case UInt8(ascii: "y") where intermediates == [UInt8(ascii: "$")]:
            return .reply
        case UInt8(ascii: "R"):
            return isCursorPosition(parameters) ? .reply : .input
        default:
            return .input
        }
    }

    // The position report "row ; column R" has the same form as F3 with a modifier key, "1 ; modifier R".
    // A report for row 1 therefore counts as a key.
    private static func isCursorPosition(_ parameters: String) -> Bool {
        let fields = parameters.split(separator: ";", omittingEmptySubsequences: false)
        guard fields.count == 2, let row = Int(fields[0]), Int(fields[1]) != nil else {
            return false
        }
        return row != 1
    }

    // Ctrl+\ in the kitty keyboard protocol ("92 ; modifiers u") and in the modifyOtherKeys form
    // ("27 ; modifiers ; 92 ~"). Caps Lock and Num Lock do not matter, and a key release does not count.
    private static func isDetachKey(_ parameters: String, _ final: UInt8) -> Bool {
        let fields = parameters.split(separator: ";", omittingEmptySubsequences: false).map { $0.split(separator: ":", omittingEmptySubsequences: false) }

        if final == UInt8(ascii: "u") {
            guard fields.count >= 2, fields[0].first == "92", let modifiers = fields[1].first.flatMap({ Int($0) }) else {
                return false
            }
            let isRelease = fields[1].count > 1 && fields[1][1] == "3"
            return isControlOnly(modifiers) && !isRelease
        }

        guard fields.count == 3, fields[0].first == "27", fields[2].first == "92", let modifiers = fields[1].first.flatMap({ Int($0) }) else {
            return false
        }
        return isControlOnly(modifiers)
    }

    private static func isControlOnly(_ encodedModifiers: Int) -> Bool {
        let control = 4
        let capsLock = 64
        let numLock = 128
        return (encodedModifiers - 1) & ~(capsLock | numLock) == control
    }
}
