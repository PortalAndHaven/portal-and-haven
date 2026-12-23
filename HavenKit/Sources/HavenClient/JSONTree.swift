import Foundation

// A JSON file as a list of rows. A row of an object or a list can open and close. The parser of
// Foundation loses the order of the keys, so this one reads the text itself.
public struct JSONTree: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case string
        case number
        // true, false and null.
        case word
        // An object or a list, with the number of its items.
        case items(Int)
    }

    public struct Row: Equatable, Sendable, Identifiable {
        public let id: Int
        public let level: Int
        // The name in an object, or the place in a list, from 0.
        public let key: String
        // As it is in the file. Empty for an object and a list.
        public let value: String
        public let kind: Kind
        // The first row after this one and after everything in it.
        public fileprivate(set) var end: Int
    }

    // A file with more rows than this opens with only its first level.
    private static let mostOpenRows = 200

    public let rows: [Row]

    // Nil for a text that is no JSON, for example one with comments, and for a file with only one
    // value.
    public init?(_ text: String) {
        var parser = Parser(text: text)
        guard let rows = parser.rows() else {
            return nil
        }
        self.rows = rows
    }

    // The rows that are closed when the file opens.
    public var closedAtFirst: Set<Int> {
        guard rows.count > Self.mostOpenRows else {
            return []
        }
        return Set(rows.lazy.filter { $0.end > $0.id + 1 }.map(\.id))
    }

    public func visibleRows(closed: Set<Int>) -> [Row] {
        guard !closed.isEmpty else {
            return rows
        }
        var visible: [Row] = []
        var next = 0
        while next < rows.count {
            let row = rows[next]
            visible.append(row)
            next = closed.contains(row.id) ? row.end : next + 1
        }
        return visible
    }

    private struct Parser {
        // A deeper file would use up the stack of the thread.
        private static let deepest = 200

        private let bytes: [UInt8]
        private var place = 0
        private var found: [Row] = []

        init(text: String) {
            bytes = Array(text.utf8)
        }

        mutating func rows() -> [Row]? {
            skipSpaces()
            guard readTheItems(level: 0) != nil, !found.isEmpty else {
                return nil
            }
            skipSpaces()
            return place == bytes.count ? found : nil
        }

        // Reads an object or a list and gives the number of its items. Nil for a fault.
        private mutating func readTheItems(level: Int) -> Int? {
            guard level < Self.deepest, let open = take(UInt8(ascii: "{")) ? UInt8(ascii: "}") : take(UInt8(ascii: "[")) ? UInt8(ascii: "]") : nil else {
                return nil
            }
            let isAnObject = open == UInt8(ascii: "}")
            var count = 0
            skipSpaces()
            if take(open) {
                return 0
            }
            while true {
                skipSpaces()
                var key = String(count)
                if isAnObject {
                    guard let name = string() else {
                        return nil
                    }
                    key = Self.unescaped(name)
                    skipSpaces()
                    guard take(UInt8(ascii: ":")) else {
                        return nil
                    }
                    skipSpaces()
                }
                guard readTheValue(key: key, level: level) else {
                    return nil
                }
                count += 1
                skipSpaces()
                if take(open) {
                    return count
                }
                guard take(UInt8(ascii: ",")) else {
                    return nil
                }
            }
        }

        private mutating func readTheValue(key: String, level: Int) -> Bool {
            guard place < bytes.count else {
                return false
            }
            let id = found.count
            switch bytes[place] {
            case UInt8(ascii: "{"), UInt8(ascii: "["):
                found.append(Row(id: id, level: level, key: key, value: "", kind: .items(0), end: id + 1))
                guard let count = readTheItems(level: level + 1) else {
                    return false
                }
                found[id] = Row(id: id, level: level, key: key, value: "", kind: .items(count), end: found.count)
                return true
            case UInt8(ascii: "\""):
                guard let text = string() else {
                    return false
                }
                found.append(Row(id: id, level: level, key: key, value: text, kind: .string, end: id + 1))
                return true
            default:
                let start = place
                while place < bytes.count, Self.isInAWord(bytes[place]) {
                    place += 1
                }
                let word = String(decoding: bytes[start..<place], as: UTF8.self)
                let isAWord = ["true", "false", "null"].contains(word)
                guard isAWord || Double(word) != nil else {
                    return false
                }
                found.append(Row(id: id, level: level, key: key, value: word, kind: isAWord ? .word : .number, end: id + 1))
                return true
            }
        }

        // With its quotes.
        private mutating func string() -> String? {
            let start = place
            guard take(UInt8(ascii: "\"")) else {
                return nil
            }
            while place < bytes.count {
                switch bytes[place] {
                case UInt8(ascii: "\\"):
                    place += 2
                case UInt8(ascii: "\""):
                    place += 1
                    return String(decoding: bytes[start..<place], as: UTF8.self)
                default:
                    place += 1
                }
            }
            return nil
        }

        private static func unescaped(_ name: String) -> String {
            guard name.contains("\\") else {
                return String(name.dropFirst().dropLast())
            }
            return (try? JSONDecoder().decode(String.self, from: Data(name.utf8))) ?? String(name.dropFirst().dropLast())
        }

        private mutating func take(_ byte: UInt8) -> Bool {
            guard place < bytes.count, bytes[place] == byte else {
                return false
            }
            place += 1
            return true
        }

        private mutating func skipSpaces() {
            while place < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[place]) {
                place += 1
            }
        }

        private static func isInAWord(_ byte: UInt8) -> Bool {
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "0")...UInt8(ascii: "9"): true
            case UInt8(ascii: "."), UInt8(ascii: "-"), UInt8(ascii: "+"): true
            default: false
            }
        }
    }
}
