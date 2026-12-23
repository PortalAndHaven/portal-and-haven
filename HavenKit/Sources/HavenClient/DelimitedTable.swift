import Foundation

// A CSV or a TSV file as a table.
public struct DelimitedTable: Equatable, Sendable {
    public struct Column: Equatable, Sendable {
        public let name: String
        // A column with only numbers has them at its right side. The numbers of an id are names.
        public let isAtTheRight: Bool
    }

    // These first rows tell what a column has. A file can have many thousand rows.
    private static let rowsOfTheSample = 500

    public let columns: [Column]
    // Each row can have fewer cells than the table has columns.
    public let rows: [[String]]

    // Nil for a text with fewer than two columns or with no row below the names.
    public init?(_ text: String, isTabSeparated: Bool = false) {
        let separator = isTabSeparated ? UInt8(ascii: "\t") : Self.separator(of: text)
        var lines = Self.cells(of: text, separator: separator)
        guard let count = lines.lazy.map(\.count).max(), count > 1, lines.count > 1 else {
            return nil
        }
        let sample = lines.dropFirst().prefix(Self.rowsOfTheSample)
        let hasNumbers = (0..<count).map { column in
            let cells = sample.compactMap { $0.indices.contains(column) && !$0[column].isEmpty ? $0[column] : nil }
            return !cells.isEmpty && cells.allSatisfy(Self.isANumber)
        }
        // A first row with a number in a column of numbers has no names.
        let hasNames = !zip(lines[0], hasNumbers).contains { cell, isNumber in isNumber && Self.isANumber(cell) }
        let names = hasNames ? lines.removeFirst() : (1...count).map(String.init)
        columns = (0..<count).map { column in
            let name = names.indices.contains(column) ? names[column] : ""
            return Column(name: name, isAtTheRight: hasNumbers[column] && !Self.isAnID(name))
        }
        rows = lines
    }

    private static func isAnID(_ name: String) -> Bool {
        let name = name.lowercased()
        return name == "id" || name.hasSuffix("_id") || name.hasSuffix(" id")
    }

    // The programs of some countries write ";" because "," is in their numbers.
    private static func separator(of text: String) -> UInt8 {
        let firstLine = text.utf8.prefix { $0 != 0x0A && $0 != 0x0D }
        let marks = [UInt8(ascii: ","), UInt8(ascii: ";"), UInt8(ascii: "\t"), UInt8(ascii: "|")]
        let counts = marks.map { mark in firstLine.count { $0 == mark } }
        let most = counts.max() ?? 0
        return most > 0 ? marks[counts.firstIndex(of: most) ?? 0] : marks[0]
    }

    // A cell in quotes can have the separator, a new line and "" for one quote in it.
    private static func cells(of text: String, separator: UInt8) -> [[String]] {
        let quote = UInt8(ascii: "\"")
        var rows: [[String]] = []
        var row: [String] = []
        var cell: [UInt8] = []
        var isInQuotes = false
        var isAfterAQuote = false

        func endTheRow() {
            row.append(String(decoding: cell, as: UTF8.self))
            cell.removeAll(keepingCapacity: true)
            if row != [""] {
                rows.append(row)
            }
            row = []
        }

        for byte in text.utf8 {
            if isInQuotes, !isAfterAQuote {
                if byte == quote {
                    isAfterAQuote = true
                } else {
                    cell.append(byte)
                }
                continue
            }
            if isAfterAQuote, byte == quote {
                cell.append(quote)
                isAfterAQuote = false
                continue
            }
            isInQuotes = false
            isAfterAQuote = false
            switch byte {
            case quote where cell.isEmpty:
                isInQuotes = true
            case separator:
                row.append(String(decoding: cell, as: UTF8.self))
                cell.removeAll(keepingCapacity: true)
            case 0x0A, 0x0D:
                // The second mark of "\r\n" gives an empty row, which does not count.
                endTheRow()
            default:
                cell.append(byte)
            }
        }
        endTheRow()
        return rows
    }

    private static func isANumber(_ cell: String) -> Bool {
        var hasADigit = false
        for byte in cell.utf8 {
            switch byte {
            case UInt8(ascii: "0")...UInt8(ascii: "9"): hasADigit = true
            case UInt8(ascii: "."), UInt8(ascii: ","), UInt8(ascii: "-"), UInt8(ascii: "+"), UInt8(ascii: "%"), UInt8(ascii: " "): break
            default: return false
            }
        }
        // A date such as 2026-12-22 is no number.
        return hasADigit && !cell.dropFirst().contains("-")
    }
}
