import Foundation

// A part of a text file that the viewer shows in a color of its own.
public struct CodeToken: Equatable, Sendable {
    public enum Kind: Sendable {
        case keyword
        // The name of a type, a key or an attribute.
        case type
        case string
        // A number or a constant.
        case number
        case comment
        case removal
    }

    public let kind: Kind
    // The place in the text, in the units of NSString.
    public let range: Range<Int>
}

// Finds the parts with a color. It reads the text one time from the start to the end and knows no
// grammar. So a color can be wrong in a rare place, and each text gives a result.
public struct CodeTokens {
    private typealias Unit = UInt16

    private enum Character {
        static let tab: Unit = 0x09
        static let newLine: Unit = 0x0A
        static let returnMark: Unit = 0x0D
        static let space: Unit = 0x20
        static let hash: Unit = 0x23
        static let dollar: Unit = 0x24
        static let dash: Unit = 0x2D
        static let dot: Unit = 0x2E
        static let slash: Unit = 0x2F
        static let colon: Unit = 0x3A
        static let less: Unit = 0x3C
        static let equals: Unit = 0x3D
        static let greater: Unit = 0x3E
        static let openBracket: Unit = 0x5B
        static let backslash: Unit = 0x5C
        static let underscore: Unit = 0x5F
        static let grave: Unit = 0x60
    }

    private struct Quote {
        let mark: [Unit]
        let takesMoreLines: Bool
        let hasEscapes: Bool
    }

    private let text: [Unit]
    private let language: CodeLanguage
    private let quotes: [Quote]
    private let lineComments: [[Unit]]
    private let blockComment: [[Unit]]
    private let marks: [[Unit]]
    private var place = 0
    private var tokens: [CodeToken] = []

    public static func find(in text: String, language: CodeLanguage) -> [CodeToken] {
        var reader = CodeTokens(text: text, language: language)
        switch language.form {
        case .program: reader.readAProgram()
        case .markup: reader.readMarkup()
        case .values: reader.readValues()
        case .markdown: reader.readMarkdown()
        case .changes: reader.readChanges()
        }
        return reader.tokens
    }

    private init(text: String, language: CodeLanguage) {
        self.text = Array(text.utf16)
        self.language = language
        quotes = language.quotes.map { Quote(mark: Array($0.mark.utf16), takesMoreLines: $0.takesMoreLines, hasEscapes: $0.hasEscapes) }
        lineComments = language.lineComments.map { Array($0.utf16) }
        blockComment = language.blockComment.map { Array($0.utf16) }
        marks = language.marks.map { Array($0.utf16) }
    }

    // MARK: - A program

    private mutating func readAProgram() {
        while place < text.count {
            if !takeAComment(), !takeAString(), !takeANumber(), !takeAMark(), !takeAWord() {
                place += 1
            }
        }
    }

    private mutating func takeAComment() -> Bool {
        if blockComment.count == 2, starts(with: blockComment[0]) {
            let start = place
            place += blockComment[0].count
            skip(until: blockComment[1])
            add(.comment, from: start)
            return true
        }
        guard let mark = lineComments.first(where: { starts(with: $0) }) else {
            return false
        }
        // "$#" is a value of the shell, "#[" starts an attribute of PHP, and "//" is a part of an
        // address such as "https://".
        if mark == [Character.hash], place > 0 && !isASpace(text[place - 1]) || unit(at: place + 1) == Character.openBracket {
            return false
        }
        if mark == [Character.slash, Character.slash], place > 0, text[place - 1] == Character.colon {
            return false
        }
        let start = place
        skipTheLine()
        add(.comment, from: start)
        return true
    }

    private mutating func takeAString() -> Bool {
        guard let quote = quotes.first(where: { starts(with: $0.mark) }) else {
            return false
        }
        let start = place
        skip(quote)
        add(language.hasKeysInQuotes && isBeforeAColon() ? .type : .string, from: start)
        return true
    }

    // A string that has no end on its line stops there, so one missing mark does not color the
    // rest of the file.
    private mutating func skip(_ quote: Quote) {
        place += quote.mark.count
        while place < text.count {
            if quote.hasEscapes, text[place] == Character.backslash {
                place = min(place + 2, text.count)
            } else if starts(with: quote.mark) {
                place += quote.mark.count
                return
            } else if !quote.takesMoreLines, isTheEndOfALine(text[place]) {
                return
            } else {
                place += 1
            }
        }
    }

    private mutating func takeANumber() -> Bool {
        guard isADigit(text[place]) else {
            return false
        }
        let start = place
        while place < text.count {
            let isAPoint = text[place] == Character.dot && isADigit(unit(at: place + 1) ?? 0)
            guard isAPoint || isInAWord(text[place]) else {
                break
            }
            place += 1
        }
        add(.number, from: start)
        return true
    }

    private mutating func takeAMark() -> Bool {
        guard let mark = marks.first(where: { starts(with: $0) }) else {
            return false
        }
        let start = place
        place += mark.count
        add(.keyword, from: start)
        return true
    }

    private mutating func takeAWord() -> Bool {
        guard isInAWord(text[place]) || text[place] == Character.dollar else {
            return false
        }
        let start = place
        place += 1
        while place < text.count, isInAWord(text[place]) {
            place += 1
        }
        let word = String(decoding: text[start..<place], as: UTF16.self)
        if language.stringPrefixes.contains(word.lowercased()), let quote = quotes.first(where: { starts(with: $0.mark) }) {
            skip(quote)
            add(.string, from: start)
            return true
        }
        if let kind = kind(of: word) {
            add(kind, from: start)
        }
        return true
    }

    private func kind(of word: String) -> CodeToken.Kind? {
        if language.keywords.contains(language.ignoresCase ? word.lowercased() : word) {
            return .keyword
        }
        guard !language.ignoresCase, let first = word.unicodeScalars.first, ("A"..."Z").contains(first) else {
            return nil
        }
        let hasASmallLetter = word.unicodeScalars.contains { ("a"..."z").contains($0) }
        return hasASmallLetter || word.count == 1 ? .type : .number
    }

    // MARK: - Markup

    private mutating func readMarkup() {
        while place < text.count {
            if takeAComment() {
                continue
            }
            guard text[place] == Character.less, let next = unit(at: place + 1), next == Character.slash || next == 0x21 || next == 0x3F || isALetter(next) else {
                place += 1
                continue
            }
            takeATag()
        }
    }

    private mutating func takeATag() {
        let start = place
        place += 2
        skipTheName()
        add(.keyword, from: start)
        while place < text.count, text[place] != Character.greater {
            if takeAString() {
                continue
            }
            guard isALetter(text[place]) || text[place] == Character.colon || text[place] == 0x40 else {
                place += 1
                continue
            }
            let attribute = place
            place += 1
            skipTheName()
            add(.type, from: attribute)
        }
        guard place < text.count else {
            return
        }
        let end = place > 0 && text[place - 1] == Character.slash ? place - 1 : place
        place += 1
        add(.keyword, from: end)
    }

    private mutating func skipTheName() {
        while place < text.count, isInAWord(text[place]) || [Character.dash, Character.colon, Character.dot].contains(text[place]) {
            place += 1
        }
    }

    // MARK: - Names and values

    private mutating func readValues() {
        while place < text.count {
            readTheLineOfAValue()
        }
    }

    private mutating func readTheLineOfAValue() {
        skipSpaces()
        while unit(at: place) == Character.dash, unit(at: place + 1).map(isASpace) ?? false {
            place += 1
            skipSpaces()
        }
        guard place < text.count, !isTheEndOfALine(text[place]) else {
            place += 1
            return
        }
        let end = endOfTheLine()
        if text[place] == Character.openBracket {
            let start = place
            place = end
            add(.keyword, from: start)
            return
        }
        if !lineComments.contains(where: { starts(with: $0) }), let mark = (place..<end).first(where: isTheMarkOfAValue) {
            let start = place
            place = mark
            add(.type, from: start)
            place += 1
        }
        while place < end {
            // A mark inside a word is no start of a string, as in "don't".
            let isInside = place > 0 && isInAWord(text[place - 1])
            if takeAComment() || (!isInside && takeAString()) || takeANumber() {
                continue
            }
            let start = place
            guard isInAWord(text[place]) else {
                place += 1
                continue
            }
            while place < end, isInAWord(text[place]) {
                place += 1
            }
            if language.keywords.contains(String(decoding: text[start..<place], as: UTF16.self).lowercased()) {
                add(.keyword, from: start)
            }
        }
    }

    // ":" is only a mark before a space or at the end, as in YAML. The time "09:41" has none.
    private func isTheMarkOfAValue(_ place: Int) -> Bool {
        if text[place] == Character.equals {
            return true
        }
        return text[place] == Character.colon && (unit(at: place + 1).map { isASpace($0) } ?? true)
    }

    // MARK: - Markdown

    private mutating func readMarkdown() {
        var isInACodeBlock = false
        while place < text.count {
            let start = place
            skipSpaces()
            let end = endOfTheLine()
            if starts(with: Array(repeating: Character.grave, count: 3)) {
                isInACodeBlock.toggle()
                place = end
                add(.string, from: start)
            } else if isInACodeBlock {
                place = end
                add(.string, from: start)
            } else if unit(at: place) == Character.hash {
                place = end
                add(.keyword, from: start)
            } else if unit(at: place) == Character.greater {
                place = end
                add(.comment, from: start)
            } else {
                readTheCode(until: end)
            }
            place = end + 1
        }
    }

    private mutating func readTheCode(until end: Int) {
        while place < end {
            guard text[place] == Character.grave, let close = text[(place + 1)..<end].firstIndex(of: Character.grave) else {
                place += 1
                continue
            }
            let start = place
            place = close + 1
            add(.string, from: start)
        }
    }

    // MARK: - Changes

    private mutating func readChanges() {
        while place < text.count {
            let start = place
            place = endOfTheLine()
            switch text[start..<place].first {
            case 0x2B: add(.string, from: start)
            case Character.dash: add(.removal, from: start)
            case 0x40: add(.type, from: start)
            default: break
            }
            place += 1
        }
    }

    // MARK: - The text

    private mutating func add(_ kind: CodeToken.Kind, from start: Int) {
        if start < place {
            tokens.append(CodeToken(kind: kind, range: start..<place))
        }
    }

    private func unit(at place: Int) -> Unit? {
        text.indices.contains(place) ? text[place] : nil
    }

    private func starts(with mark: [Unit]) -> Bool {
        guard place + mark.count <= text.count else {
            return false
        }
        return mark.indices.allSatisfy { text[place + $0] == mark[$0] }
    }

    private mutating func skip(until mark: [Unit]) {
        while place < text.count, !starts(with: mark) {
            place += 1
        }
        place = min(place + mark.count, text.count)
    }

    private mutating func skipTheLine() {
        place = endOfTheLine()
    }

    private func endOfTheLine() -> Int {
        var end = place
        while end < text.count, !isTheEndOfALine(text[end]) {
            end += 1
        }
        return end
    }

    private mutating func skipSpaces() {
        while place < text.count, text[place] == Character.space || text[place] == Character.tab {
            place += 1
        }
    }

    private func isBeforeAColon() -> Bool {
        var next = place
        while next < text.count, isASpace(text[next]) {
            next += 1
        }
        return unit(at: next) == Character.colon
    }

    private func isTheEndOfALine(_ unit: Unit) -> Bool {
        unit == Character.newLine || unit == Character.returnMark
    }

    private func isASpace(_ unit: Unit) -> Bool {
        unit == Character.space || unit == Character.tab || isTheEndOfALine(unit)
    }

    private func isADigit(_ unit: Unit) -> Bool {
        (0x30...0x39).contains(unit)
    }

    private func isALetter(_ unit: Unit) -> Bool {
        (0x41...0x5A).contains(unit) || (0x61...0x7A).contains(unit)
    }

    private func isInAWord(_ unit: Unit) -> Bool {
        isALetter(unit) || isADigit(unit) || unit == Character.underscore || unit >= 0x80
    }
}
