// The answer of a terminal to "where is the cursor?": ESC [ row ; column R.
package struct CursorReport: Equatable, Sendable {
    package static let question = Array("\u{1B}[6n".utf8)

    // The row and the column count from 1.
    package var row: Int
    package var column: Int

    // The bytes around the answer, for example a key that the user pressed in the same moment.
    package var otherBytes: [UInt8]

    package static func find(in bytes: [UInt8]) -> CursorReport? {
        var start = 0
        while let escape = bytes[start...].firstIndex(of: 0x1B) {
            if let (report, end) = read(bytes, at: escape) {
                return CursorReport(row: report.row, column: report.column, otherBytes: Array(bytes[..<escape] + bytes[end...]))
            }
            start = escape + 1
        }
        return nil
    }

    private static func read(_ bytes: [UInt8], at escape: Int) -> ((row: Int, column: Int), Int)? {
        guard escape + 1 < bytes.count, bytes[escape + 1] == UInt8(ascii: "[") else {
            return nil
        }
        var index = escape + 2
        guard let row = number(bytes, &index), index < bytes.count, bytes[index] == UInt8(ascii: ";") else {
            return nil
        }
        index += 1
        guard let column = number(bytes, &index), index < bytes.count, bytes[index] == UInt8(ascii: "R") else {
            return nil
        }
        return ((row, column), index + 1)
    }

    private static func number(_ bytes: [UInt8], _ index: inout Int) -> Int? {
        let start = index
        var value = 0
        while index < bytes.count, (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(bytes[index]), index - start < 6 {
            value = value * 10 + Int(bytes[index] - UInt8(ascii: "0"))
            index += 1
        }
        return index > start ? value : nil
    }
}
