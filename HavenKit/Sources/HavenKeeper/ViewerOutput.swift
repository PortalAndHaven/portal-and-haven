// The output of a session for a different person, who gets only what the screen shows.
//
// A program also tells its terminal things that the screen does not show: the title of the window, the
// folder, the address behind a link, a text for the clipboard and a notification. These sequences (OSC,
// DCS, APC, PM and SOS) do not pass. Of the OSC sequences, only those for the colors pass.
struct ViewerOutput {
    private enum State: Equatable {
        case text
        case escape
        // A sequence without a text. It ends with a byte from `end` to "~".
        case sequence(end: UInt8)
        // The start of an OSC sequence, with the digits of its number so far.
        case number([UInt8])
        case colors
        // A sequence that does not pass. Only an OSC sequence also ends with a bell.
        case dropping(endsWithBell: Bool)
        case escapeInDropping(endsWithBell: Bool)
    }

    private static let escape: UInt8 = 0x1B
    private static let bell: UInt8 = 0x07
    private static let cancels: Set<UInt8> = [0x18, 0x1A]
    // A CSI sequence ends with a letter or a sign from "@". A short one, such as `ESC ( 0`, also ends with
    // a number.
    private static let endOfCSI = UInt8(ascii: "@")
    private static let endOfAShortSequence = UInt8(ascii: "0")
    // The numbers and the signs between them in a CSI sequence. None of them ends one.
    private static let valuesInACSI = UInt8(ascii: "0")...UInt8(ascii: "?")
    private static let longestNumber = 4
    private static let colorNumbers: Set<Int> = Set([4, 5, 104, 105]).union(10...19).union(110...119)

    private var state: State

    // `startsInASequence` is for output whose earlier bytes are not known. Its first text passes only
    // after the end of that sequence. A bell does not end each kind of sequence, so here it ends none.
    init(startsInASequence: Bool = false) {
        state = startsInASequence ? .dropping(endsWithBell: false) : .text
    }

    mutating func pass<Bytes: Collection>(_ bytes: Bytes) -> [UInt8] where Bytes.Element == UInt8 {
        if let passed = bytes.withContiguousStorageIfAvailable({ pass($0) }) {
            return passed
        }
        return Array(bytes).withUnsafeBufferPointer { pass($0) }
    }

    // The earlier output of a session can be large, and each window of the session waits for this. So a
    // text and the inside of a sequence pass in one piece.
    private mutating func pass(_ bytes: UnsafeBufferPointer<UInt8>) -> [UInt8] {
        var passed: [UInt8] = []
        passed.reserveCapacity(bytes.count)
        var index = 0
        while index < bytes.count {
            let end = endOfThePiece(in: bytes, from: index)
            guard end > index else {
                take(bytes[index], &passed)
                index += 1
                continue
            }
            passed.append(contentsOf: bytes[index..<end])
            index = end
        }
        return passed
    }

    // The end of the bytes from `start` that pass and that do not change the state. The same as `start` when
    // there are none.
    private func endOfThePiece(in bytes: UnsafeBufferPointer<UInt8>, from start: Int) -> Int {
        var end = start
        switch state {
        case .text:
            while end < bytes.count, bytes[end] != Self.escape {
                end += 1
            }
        case .sequence(end: Self.endOfCSI):
            while end < bytes.count, Self.valuesInACSI.contains(bytes[end]) {
                end += 1
            }
        case .sequence, .escape, .number, .colors, .dropping, .escapeInDropping:
            break
        }
        return end
    }

    private mutating func take(_ byte: UInt8, _ passed: inout [UInt8]) {
        switch state {
        case .text:
            if byte == Self.escape {
                state = .escape
                return
            }
            passed.append(byte)
        case .escape:
            takeAfterEscape(byte, &passed)
        case .sequence(let end):
            takeInSequence(byte, endsFrom: end, &passed)
        case .number(let digits):
            takeInNumber(byte, digits, &passed)
        case .colors:
            if byte == Self.escape {
                state = .escape
                return
            }
            passed.append(byte)
            if byte == Self.bell || Self.cancels.contains(byte) {
                state = .text
            }
        case .dropping(let endsWithBell):
            if byte == Self.escape {
                state = .escapeInDropping(endsWithBell: endsWithBell)
                return
            }
            if Self.cancels.contains(byte) || (endsWithBell && byte == Self.bell) {
                state = .text
            }
        case .escapeInDropping:
            // The two bytes `ESC \` are the end of the sequence. A different byte starts a new sequence.
            if byte == UInt8(ascii: "\\") {
                state = .text
                return
            }
            takeAfterEscape(byte, &passed)
        }
    }

    // After an escape and in a sequence, a terminal reads a byte from 0x80 to 0x9F as an escape and a
    // letter in one. So each of these bytes must do here what it does in the terminal.
    private mutating func takeAfterEscape(_ byte: UInt8, _ passed: inout [UInt8]) {
        switch byte {
        case UInt8(ascii: "]"):
            state = .number([])
        case UInt8(ascii: "P"), UInt8(ascii: "X"), UInt8(ascii: "^"), UInt8(ascii: "_"), 0x90, 0x98, 0x9E, 0x9F:
            state = .dropping(endsWithBell: false)
        case 0x9D:
            state = .dropping(endsWithBell: true)
        case UInt8(ascii: "["), 0x9B:
            passed += [Self.escape, UInt8(ascii: "[")]
            state = .sequence(end: Self.endOfCSI)
        case 0x20...0x2F:
            passed += [Self.escape, byte]
            state = .sequence(end: Self.endOfAShortSequence)
        case _ where Self.cancels.contains(byte):
            passed.append(byte)
            state = .text
        // The terminal does a control byte at once and still waits for the rest of the sequence.
        case Self.escape:
            state = .escape
        case 0x00...0x1F:
            passed.append(byte)
            state = .escape
        case 0x7F, 0xA0...0xFF:
            state = .escape
        case 0x80...0x9F:
            state = .text
        default:
            passed += [Self.escape, byte]
            state = .text
        }
    }

    private mutating func takeInSequence(_ byte: UInt8, endsFrom end: UInt8, _ passed: inout [UInt8]) {
        switch byte {
        case Self.escape:
            state = .escape
        case 0x90, 0x98, 0x9E, 0x9F:
            state = .dropping(endsWithBell: false)
        case 0x9D:
            state = .dropping(endsWithBell: true)
        case 0x9B:
            passed += [Self.escape, UInt8(ascii: "[")]
            state = .sequence(end: Self.endOfCSI)
        case end...0x7E, 0x80...0x9F:
            passed.append(byte)
            state = .text
        default:
            passed.append(byte)
            if Self.cancels.contains(byte) {
                state = .text
            }
        }
    }

    private mutating func takeInNumber(_ byte: UInt8, _ digits: [UInt8], _ passed: inout [UInt8]) {
        if (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte), digits.count < Self.longestNumber {
            state = .number(digits + [byte])
            return
        }
        if Self.cancels.contains(byte) {
            state = .text
            return
        }
        let isForColors = Int(String(decoding: digits, as: UTF8.self)).map(Self.colorNumbers.contains) ?? false
        let isTheEnd = byte == Self.bell || byte == Self.escape
        guard isForColors, isTheEnd || byte == UInt8(ascii: ";") else {
            state = .dropping(endsWithBell: true)
            take(byte, &passed)
            return
        }
        passed += [Self.escape, UInt8(ascii: "]")] + digits
        state = .colors
        take(byte, &passed)
    }
}
