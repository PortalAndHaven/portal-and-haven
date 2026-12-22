import Foundation

// One row of a terminal as the user sees it.
public struct TerminalRow: Equatable, Sendable {
    public let text: String
    // True when the terminal itself put the rest of a long line on the next row. A program such as
    // Claude Code breaks its lines itself, and the terminal does not know that.
    public let continues: Bool

    public init(text: String, continues: Bool = false) {
        self.text = text
        self.continues = continues
    }

    // The number of characters before a column. Some characters take two columns.
    func offset(ofColumn column: Int) -> Int {
        var end = 0
        for (offset, character) in text.enumerated() {
            end += Self.isWide(character) ? 2 : 1
            if column < end {
                return offset
            }
        }
        return text.count
    }

    // The characters of Chinese, Japanese and Korean, and the emoji.
    private static let wide: [ClosedRange<UInt32>] = [
        0x1100...0x115F, 0x2E80...0x303E, 0x3041...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE6F, 0xFF00...0xFF60, 0xFFE0...0xFFE6, 0x20000...0x3FFFD,
    ]

    private static func isWide(_ character: Character) -> Bool {
        guard let first = character.unicodeScalars.first else {
            return false
        }
        return first.properties.isEmojiPresentation || wide.contains { $0.contains(first.value) }
    }
}

// Finds the path below the finger or the pointer. The terminal engine finds only a path with a "/",
// and it stops at the end of a row that the program broke. Claude Code shows "Update(README.md)", and
// on an iPhone a long path takes two rows.
//
// The text cannot tell for sure what is a path. So this gives a path only for a text that looks like
// a file. Nothing opens by itself: Haven looks if the file is there.
public enum PathInTerminal {
    public static func find(in rows: [TerminalRow], row: Int, column: Int, columns: Int) -> FileLink? {
        guard rows.indices.contains(row), column >= 0 else {
            return nil
        }
        let offset = rows[row].offset(ofColumn: column)
        guard offset < rows[row].text.count else {
            return nil
        }
        // A long line of the terminal can have more than two rows.
        var first = row
        while first > 0, rows[first - 1].continues {
            first -= 1
        }
        var last = row
        while last < rows.count - 1, rows[last].continues {
            last += 1
        }
        let line = Array(rows[first...last].map(\.text).joined())
        let position = rows[first..<row].reduce(offset) { $0 + $1.text.count }
        let before = first > 0 ? Array(rows[first - 1].text) : []
        let after = last < rows.count - 1 ? Array(rows[last + 1].text) : []

        // A path that takes two rows wins from its half on one row.
        for joined in joins(line, position, before: before, after: after, columns: columns) {
            let found = find(in: joined.line, at: joined.position)
            if let found, found.range.lowerBound < joined.secondRow, joined.secondRow < found.range.upperBound, found.isSure || isOnePath(joined, found) {
                return found.link
            }
        }
        return find(in: line, at: position)?.link
    }

    // The text that the user selected by hand is a path as a whole, also with spaces.
    public static func selected(_ text: String) -> FileLink? {
        link(text.trimmingCharacters(in: .whitespacesAndNewlines), in: .quotes)
    }

    // MARK: - Two rows

    private struct Joined {
        let line: [Character]
        let position: Int
        // A path that does not go over this place is a path of one row.
        let secondRow: Int
    }

    // A program breaks a word only at the end of a full row. It can keep some columns free at the
    // right, and it starts the next row with spaces.
    private static let mostFreeColumns = 6

    private static func isOnePath(_ joined: Joined, _ found: Found) -> Bool {
        guard FileNames.hasAKnownExtension(found.link.path) else {
            return false
        }
        // A list can have a full path on each row.
        let halves = [joined.line[found.range.lowerBound..<joined.secondRow], joined.line[joined.secondRow..<found.range.upperBound]]
        return !halves.allSatisfy { FileNames.hasAKnownExtension(String($0)) }
    }

    private static func joins(_ line: [Character], _ position: Int, before: [Character], after: [Character], columns: Int) -> [Joined] {
        func isFull(_ row: [Character]) -> Bool {
            row.count >= columns - mostFreeColumns && row.last?.isWhitespace == false
        }
        func withoutMargin(_ row: [Character]) -> [Character] {
            Array(row.drop { $0 == " " || isDrawing($0) })
        }
        var joined: [Joined] = []
        if isFull(line), !after.isEmpty {
            joined.append(Joined(line: line + withoutMargin(after), position: position, secondRow: line.count))
        }
        if isFull(before) {
            let rest = withoutMargin(line)
            let margin = line.count - rest.count
            if position >= margin {
                joined.append(Joined(line: before + rest, position: before.count + position - margin, secondRow: before.count))
            }
        }
        return joined
    }

    // The lines of a box around the text.
    private static func isDrawing(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { (0x2500...0x259F).contains($0.value) }
    }

    // MARK: - One line

    private struct Found {
        let link: FileLink
        let range: Range<Int>
        // True when the text says that this is a file, as a step of Claude Code does.
        var isSure = false
    }

    private static func find(in line: [Character], at position: Int) -> Found? {
        if let quoted = insideQuotes(line, position), quoted.isSure {
            return quoted
        }
        return insideAToolCall(line, position) ?? wholeLine(line) ?? word(in: line, at: position) ?? insideQuotes(line, position)
    }

    // "Read 'docs/My notes.md'". A command can be in quotes too, as in "`cat docs/notes.md`". So a text
    // with a space is only sure when it starts with a folder and is not between two "`".
    private static func insideQuotes(_ line: [Character], _ position: Int) -> Found? {
        for quote in ["\"", "'", "`"] as [Character] {
            guard
                line[position] != quote,
                let start = line[..<position].lastIndex(of: quote),
                let end = line[position...].firstIndex(of: quote)
            else {
                continue
            }
            // The "'" of "it's" is no quote.
            guard start == 0 || !line[start - 1].isLetter, end == line.count - 1 || !line[end + 1].isLetter else {
                continue
            }
            let range = (start + 1)..<end
            guard let link = link(String(line[range]), in: .quotes) else {
                continue
            }
            let firstWord = line[range].prefix { $0 != " " }
            return Found(link: link, range: range, isSure: firstWord.count == range.count || quote != "`" && firstWord.contains("/"))
        }
        return nil
    }

    // Claude Code shows the file of a step as "Update(app/My file.php)". For a part of a file, a text
    // comes after the path: "Read(app/User.php · lines 1-20)".
    private static let stepsWithAFile: Set<String> = ["Create", "Edit", "MultiEdit", "NotebookEdit", "Read", "Update", "View", "Write"]

    private static func insideAToolCall(_ line: [Character], _ position: Int) -> Found? {
        guard let open = line[..<position].firstIndex(of: "(") else {
            return nil
        }
        let step = line[..<open].reversed().prefix { $0.isLetter }.reversed()
        guard stepsWithAFile.contains(String(step)), let close = closingBracket(of: open, in: line) else {
            return nil
        }
        var end = open + 1
        while end < close, line[end] != "·" {
            end += 1
        }
        while end > open + 1, end < close, line[end - 1] == " " {
            end -= 1
        }
        let range = (open + 1)..<end
        guard range.contains(position), let link = link(String(line[range]), in: .step) else {
            return nil
        }
        return Found(link: link, range: range, isSure: true)
    }

    // The characters around the finger up to a space, a quote or a sign that no path has.
    private static func word(in line: [Character], at position: Int) -> Found? {
        func isPart(_ index: Int) -> Bool {
            let character = line[index]
            if character == " " {
                return index > 0 && line[index - 1] == "\\"
            }
            return !character.isWhitespace && !"\"'`<>|,;".contains(character) && !isDrawing(character)
        }
        guard isPart(position) else {
            return nil
        }
        let start = (0..<position).last { !isPart($0) }.map { $0 + 1 } ?? 0
        let end = (position..<line.count).first { !isPart($0) } ?? line.count
        let range = withoutBrackets(line, start..<end, position)
        var text = String(line[range])
        guard !text.contains("://") else {
            return nil
        }
        // "@app/User.php" is a file in a question to Claude Code, and "--file=app/User.php" is an
        // option of a program.
        if text.hasPrefix("@") {
            text.removeFirst()
        }
        if let equals = text.lastIndex(of: "="), text[equals...].contains("/") {
            text = String(text[text.index(after: equals)...])
        }
        return link(text.replacing("\\ ", with: " "), in: .word).map { Found(link: $0, range: range) }
    }

    // MARK: - Brackets

    private static let brackets: [Character: Character] = [")": "(", "]": "[", "}": "{"]

    private static func closingBracket(of open: Int, in line: [Character]) -> Int? {
        var depth = 0
        for index in open..<line.count {
            if line[index] == "(" {
                depth += 1
            } else if line[index] == ")" {
                depth -= 1
                if depth == 0 {
                    return index
                }
            }
        }
        return nil
    }

    // Takes away the brackets around a path, and keeps those that are a part of it: "(app/User.php)",
    // "Update(app/User.php" and "app/(shop)/[id].tsx".
    private static func withoutBrackets(_ line: [Character], _ word: Range<Int>, _ position: Int) -> Range<Int> {
        var range = word
        while true {
            var open: [Int] = []
            var alone: [Int] = []
            var around: Range<Int>?
            for index in range {
                if brackets.values.contains(line[index]) {
                    open.append(index)
                } else if let opening = brackets[line[index]] {
                    guard let last = open.last, line[last] == opening else {
                        alone.append(index)
                        continue
                    }
                    open.removeLast()
                    // After the text of a link in Markdown comes its address: "[app/User.php](https://...)".
                    let rest = line[(index + 1)..<range.upperBound]
                    let isAtTheEnd = rest.allSatisfy { ".:!?".contains($0) } || line[index] == "]" && rest.first == "("
                    if last < position, position < index, isAtTheEnd, !line[range.lowerBound..<last].contains("/") {
                        around = (last + 1)..<index
                    }
                }
            }
            if let around {
                range = around
                continue
            }
            // The line of "User.php(12" stays with its path.
            guard let bracket = (alone + open).first(where: { $0 != position && !(line[$0] == "(" && $0 > position && isALine(line[($0 + 1)..<range.upperBound])) }) else {
                return range
            }
            range = bracket < position ? (bracket + 1)..<range.upperBound : range.lowerBound..<bracket
        }
    }

    private static func isALine(_ text: ArraySlice<Character>) -> Bool {
        !text.isEmpty && text.allSatisfy(\.isNumber)
    }

    // MARK: - A line that is only a path

    // A command such as `find` gives one path on each line. Only then a bare path can have spaces.
    private static func wholeLine(_ line: [Character]) -> Found? {
        let text = String(line).trimmingCharacters(in: .whitespaces)
        guard text.contains(" "), ["/", "~/", "./"].contains(where: text.hasPrefix), ![" /", " ~/", " -", "  "].contains(where: text.contains) else {
            return nil
        }
        // "/Users/someone/build.sh makes app.js" is a sentence.
        guard !FileNames.hasAKnownExtension(String(text.prefix { $0 != " " })), let link = link(text, in: .line), FileNames.hasAKnownExtension(link.path) else {
            return nil
        }
        return Found(link: link, range: 0..<line.count)
    }

    // MARK: - What looks like a file

    private enum Place {
        case word
        case quotes
        case step
        case line
    }

    private static func link(_ text: String, in place: Place) -> FileLink? {
        var text = text
        while let last = text.last, ".,:;!?".contains(last), !text.hasSuffix("/.."), !text.hasSuffix("/.") {
            text.removeLast()
        }
        guard let link = FileLink(pathWithLine: text), looksLikeAFile(link.path, in: place) else {
            return nil
        }
        return link
    }

    private static func looksLikeAFile(_ path: String, in place: Place) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard let name = parts.last, !path.contains("//"), !path.contains("*") else {
            return false
        }
        if path.hasPrefix("~/") || path.hasPrefix("./") || path.hasPrefix("../") {
            return true
        }
        if path.hasPrefix("/") {
            // "/effort" is a command of Claude Code.
            return parts.count > 1 || FileNames.hasAnExtension(name)
        }
        if place == .step {
            return true
        }
        guard path.contains("/") else {
            return FileNames.isKnown(name)
        }
        // "and/or" is no file, and "example.com/page.html" is a web address.
        return FileNames.hasAnExtension(name) && !FileNames.isAWebAddress(parts[0])
    }
}

// The names that a text can have for a file.
enum FileNames {
    // A name with no folder before it, such as "README.md", must be of a known kind. In the text of a
    // program, "user.name" and "example.com" look the same.
    private static let extensions: Set<String> = [
        // Code
        "astro", "bash", "bat", "blade", "c", "cc", "cjs", "clj", "cpp", "cs", "css", "cts", "dart", "ex", "exs", "fish", "go",
        "gql", "graphql", "gradle", "h", "hpp", "hs", "htm", "html", "java", "js", "json", "json5", "jsonc", "jsonl", "jsx", "kt", "kts",
        "less", "lua", "m", "mdx", "mjs", "mm", "mts", "ntriples", "php", "phtml", "pl", "proto", "prisma", "ps1", "py", "r", "rb", "rs", "sass",
        "scala", "scss", "sh", "sql", "svelte", "swift", "tf", "tpl", "ts", "tsx", "twig", "vue", "wasm", "xml", "xsd", "xsl", "zig", "zsh",
        // Settings and texts
        "cfg", "conf", "crt", "csv", "diff", "env", "example", "ics", "ini", "key", "lock", "log", "markdown", "md", "neon", "patch", "pem",
        "plist", "properties", "rst", "strings", "tex", "toml", "tsv", "txt", "xcconfig", "yaml", "yml",
        // Images, documents, sound and video
        "ai", "avif", "bmp", "doc", "docx", "eps", "epub", "gif", "heic", "ico", "icns", "jpeg", "jpg", "key", "mov", "mp3", "mp4", "m4a", "m4v",
        "numbers", "odt", "pages", "pdf", "pen", "png", "ppt", "pptx", "psd", "rtf", "sketch", "svg", "tif", "tiff", "wav", "webm", "webp",
        "xls", "xlsx",
        // Data
        "bin", "db", "gz", "sqlite", "sqlite3", "tar", "tgz", "zip",
    ]
    private static let names: Set<String> = [
        "Dockerfile", "Gemfile", "Justfile", "LICENSE", "Makefile", "Podfile", "Procfile", "README", "Rakefile", "Vagrantfile",
        ".bashrc", ".dockerignore", ".editorconfig", ".env", ".gitattributes", ".gitignore", ".htaccess", ".npmrc", ".nvmrc", ".prettierrc", ".zprofile", ".zshrc",
    ]
    private static let webEndings: Set<String> = ["ai", "app", "be", "co", "com", "de", "dev", "eu", "io", "net", "nl", "org", "uk"]

    static func isKnown(_ name: String) -> Bool {
        names.contains(name) || name.hasPrefix(".env.") || hasAKnownExtension(name)
    }

    static func hasAKnownExtension(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else {
            return false
        }
        return extensions.contains(name[name.index(after: dot)...].lowercased())
    }

    // Also ".gitignore" and "archive.tar.gz".
    static func hasAnExtension(_ name: String) -> Bool {
        guard let dot = name.lastIndex(of: ".") else {
            return names.contains(name)
        }
        let ending = name[name.index(after: dot)...]
        return (1...16).contains(ending.count) && ending.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") } && ending.contains(where: \.isLetter)
    }

    static func isAWebAddress(_ firstPart: String) -> Bool {
        guard let dot = firstPart.lastIndex(of: "."), dot != firstPart.startIndex else {
            return false
        }
        return webEndings.contains(firstPart[firstPart.index(after: dot)...].lowercased())
    }
}
