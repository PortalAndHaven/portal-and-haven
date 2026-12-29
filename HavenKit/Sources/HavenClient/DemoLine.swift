// The text of the demo as a terminal shows it.
struct DemoSpan: Equatable, Sendable {
    enum Style {
        case plain
        case bold
        case dim
        case faint
        case green
        case accent

        // The colors of the setting "Colors and font" apply, so these are the numbers of the palette.
        var sequence: String {
            switch self {
            case .plain: "\u{1B}[0m"
            case .bold: "\u{1B}[0;1m"
            case .dim: "\u{1B}[0;90m"
            case .faint: "\u{1B}[0;2;90m"
            case .green: "\u{1B}[0;32m"
            case .accent: "\u{1B}[0;35m"
            }
        }
    }

    var text: String
    var style: Style

    init(_ text: String, _ style: Style = .plain) {
        self.text = text
        self.style = style
    }
}

// One row of the terminal.
typealias DemoRow = [DemoSpan]

extension DemoRow {
    var width: Int {
        reduce(0) { $0 + $1.text.reduce(0) { $0 + $1.cells } }
    }

    var sequence: String {
        map { $0.style.sequence + $0.text }.joined() + DemoSpan.Style.plain.sequence
    }
}

extension Character {
    // The cells of a terminal that the character takes: two for an emoji and for Chinese, Japanese
    // and Korean.
    var cells: Int {
        guard let scalar = unicodeScalars.first else {
            return 0
        }
        let isWide = scalar.properties.isEmojiPresentation || unicodeScalars.contains { $0.value == 0xFE0F }
            || (0x1100...0x115F).contains(scalar.value) || (0x2E80...0xA4CF).contains(scalar.value)
            || (0xAC00...0xD7A3).contains(scalar.value) || (0xF900...0xFAFF).contains(scalar.value)
            || (0xFE30...0xFE6F).contains(scalar.value) || (0xFF00...0xFF60).contains(scalar.value)
            || (0xFFE0...0xFFE6).contains(scalar.value) || (0x20000...0x3FFFD).contains(scalar.value)
        return isWide ? 2 : 1
    }
}

// One line of a sample text. It wraps for the width of the window.
struct DemoLine: Sendable {
    enum Wrap {
        case atWords
        // For a text that the user types: each space stays at its place.
        case atEachCharacter
    }

    private var spans: [DemoSpan]
    // The spaces before each row after the first one.
    private var indent: Int
    private var wraps: Wrap
    private var next: [DemoLine]

    init(_ spans: [DemoSpan], indent: Int = 0, wraps: Wrap = .atWords, next: [DemoLine] = []) {
        self.spans = spans
        self.indent = indent
        self.wraps = wraps
        self.next = next
    }

    static let empty = DemoLine([])

    static func plain(_ text: String) -> DemoLine {
        DemoLine([DemoSpan(text)])
    }

    static func dim(_ text: String) -> DemoLine {
        DemoLine([DemoSpan(text, .dim)])
    }

    static func accent(_ text: String) -> DemoLine {
        DemoLine([DemoSpan(text, .accent)])
    }

    // What the user asked before.
    static func asked(_ text: String) -> DemoLine {
        DemoLine([DemoSpan("> \(text.split(whereSeparator: \.isNewline).joined(separator: " "))", .dim)], indent: 2)
    }

    static func said(_ text: String, _ more: String...) -> DemoLine {
        DemoLine([DemoSpan("● "), DemoSpan(text)], indent: 2, next: more.map { DemoLine([DemoSpan("  \($0)")], indent: 2) })
    }

    static func tool(_ name: String, _ argument: String) -> DemoLine {
        DemoLine([DemoSpan("● ", .green), DemoSpan(name, .bold), DemoSpan(argument)], indent: 2)
    }

    static func result(_ text: String) -> DemoLine {
        DemoLine([DemoSpan("  ⎿  \(text)", .dim)], indent: 5)
    }

    static func busy(_ text: String) -> DemoLine {
        DemoLine([DemoSpan("✳ \(text)", .accent)])
    }

    // MARK: - The rows for a width

    func rows(columns: Int) -> [DemoRow] {
        ownRows(columns: columns) + next.flatMap { $0.rows(columns: columns) }
    }

    private func ownRows(columns: Int) -> [DemoRow] {
        var rows: [DemoRow] = []
        var row: DemoRow = []
        var width = 0

        func add(_ character: Character, _ style: DemoSpan.Style) {
            width += character.cells
            if row.last?.style == style {
                row[row.count - 1].text.append(character)
            } else {
                row.append(DemoSpan(String(character), style))
            }
        }
        func startANewRow() {
            rows.append(row)
            row = indent > 0 ? [DemoSpan(String(repeating: " ", count: indent))] : []
            width = indent
        }

        for word in words {
            let wordWidth = word.reduce(0) { $0 + $1.character.cells }
            let isASpace = word.first?.character == " "
            if wraps == .atWords, width + wordWidth > columns, width > indent {
                startANewRow()
                if isASpace {
                    continue
                }
            }
            for (character, style) in word {
                if width + character.cells > columns {
                    startANewRow()
                }
                add(character, style)
            }
        }
        return rows + [row]
    }

    // The words and the spaces between them, each character with its style.
    private var words: [[(character: Character, style: DemoSpan.Style)]] {
        var words: [[(character: Character, style: DemoSpan.Style)]] = []
        for span in spans {
            for character in span.text {
                if let last = words.last?.last, character != " ", last.character != " " {
                    words[words.count - 1].append((character, span.style))
                } else {
                    words.append([(character, span.style)])
                }
            }
        }
        return words
    }
}
