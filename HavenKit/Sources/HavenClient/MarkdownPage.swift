import Foundation

// A Markdown file as a list of blocks, from top to bottom. A list in a list and a quote are no
// blocks of their own: a block tells how deep it is. Nothing of the file loads from the web.
public struct MarkdownPage: Equatable, Sendable {
    public enum Marker: Equatable, Sendable {
        case bullet
        case number(Int)
        case task(isDone: Bool)
    }

    public enum Alignment: Equatable, Sendable {
        case left
        case center
        case right
    }

    public struct Table: Equatable, Sendable {
        public var columns: [Alignment]
        public var header: [AttributedString]
        public var rows: [[AttributedString]]
    }

    public enum Content: Equatable, Sendable {
        case heading(Int, AttributedString)
        case text(AttributedString)
        case code(String, language: String?)
        case table(Table)
        case line
    }

    public struct Block: Equatable, Sendable, Identifiable {
        // The place of the block in the page. The first block has 0.
        public let id: Int
        public var content: Content
        // The number of lists around the block.
        public var listLevel = 0
        // Only for the first block of an item of a list.
        public var marker: Marker?
        public var isQuote = false
    }

    public let blocks: [Block]

    public init(_ text: String) {
        let (settings, body) = Self.withoutSettings(text)
        var found = settings.map { [Block(id: 0, content: .code($0, language: "yaml"))] } ?? []
        found += Self.blocks(of: body, firstID: found.count)
        blocks = found
    }

    // Some files start with settings between two lines "---". They are no Markdown.
    private static func withoutSettings(_ text: String) -> (settings: String?, body: String) {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else {
            return (nil, text)
        }
        guard let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }), end > 1 else {
            return (nil, text)
        }
        // A line with a colon tells the settings from a text between two lines of the page.
        guard lines[1..<end].contains(where: { $0.contains(":") }), !lines[1].allSatisfy(\.isWhitespace) else {
            return (nil, text)
        }
        return (lines[1..<end].joined(separator: "\n"), lines[(end + 1)...].joined(separator: "\n"))
    }

    private static func blocks(of text: String, firstID: Int) -> [Block] {
        let options = AttributedString.MarkdownParsingOptions(allowsExtendedAttributes: false, interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
        guard let parsed = try? AttributedString(markdown: text, options: options) else {
            return [Block(id: firstID, content: .text(AttributedString(text)))]
        }
        var builder = Builder(firstID: firstID)
        for (intent, range) in parsed.runs[\.presentationIntent] {
            builder.add(AttributedString(parsed[range]), components: intent?.components ?? [])
        }
        return builder.blocks
    }

    private struct Builder {
        let firstID: Int
        var blocks: [Block] = []
        private var itemsWithAMarker: Set<Int> = []
        private var table: Int?
        private var row: Int?

        init(firstID: Int) {
            self.firstID = firstID
        }

        // The components go from the inside to the outside.
        mutating func add(_ part: AttributedString, components: [PresentationIntent.IntentType]) {
            guard let inside = components.first else {
                addHTML(part)
                return
            }
            var block = Block(id: firstID + blocks.count, content: .line)
            block.isQuote = components.contains { $0.kind == .blockQuote }
            block.listLevel = components.count { if case .listItem = $0.kind { true } else { false } }

            switch inside.kind {
            case .header(let level):
                block.content = .heading(level, MarkdownPage.inline(part))
            case .codeBlock(let language):
                let code = String(part.characters)
                block.content = .code(code.hasSuffix("\n") ? String(code.dropLast()) : code, language: language)
            case .thematicBreak:
                block.content = .line
            case .tableCell(let column):
                addACell(part, column: column, components: components, block: block)
                return
            default:
                block.content = .text(MarkdownPage.inline(part))
            }
            setTheMarker(of: &block, components: components)
            blocks.append(block)
        }

        private mutating func setTheMarker(of block: inout Block, components: [PresentationIntent.IntentType]) {
            guard let place = components.firstIndex(where: { if case .listItem = $0.kind { true } else { false } }) else {
                return
            }
            let item = components[place]
            guard itemsWithAMarker.insert(item.identity).inserted, case .listItem(let number) = item.kind else {
                return
            }
            let isNumbered = components.indices.contains(place + 1) && components[place + 1].kind == .orderedList
            block.marker = isNumbered ? .number(number) : .bullet
            guard !isNumbered, case .text(let text) = block.content, let isDone = MarkdownPage.task(text) else {
                return
            }
            block.marker = .task(isDone: isDone)
            block.content = .text(AttributedString(text[text.characters.index(text.startIndex, offsetBy: 4)...]))
        }

        private mutating func addACell(_ part: AttributedString, column: Int, components: [PresentationIntent.IntentType], block: Block) {
            guard components.count >= 3, case .table(let columns) = components[2].kind else {
                return
            }
            if table != components[2].identity {
                table = components[2].identity
                row = nil
                let alignments = columns.map { column -> Alignment in
                    switch column.alignment {
                    case .center: .center
                    case .right: .right
                    default: .left
                    }
                }
                var block = block
                block.content = .table(Table(columns: alignments, header: [], rows: []))
                blocks.append(block)
            }
            guard let last = blocks.indices.last, case .table(var content) = blocks[last].content else {
                return
            }
            // An empty cell has no part in the text of Foundation.
            func fill(_ cells: inout [AttributedString]) {
                cells += Array(repeating: AttributedString(), count: max(0, column - cells.count))
                cells.append(MarkdownPage.inline(part))
            }
            if components[1].kind == .tableHeaderRow {
                fill(&content.header)
            } else {
                if row != components[1].identity {
                    row = components[1].identity
                    content.rows.append([])
                }
                fill(&content.rows[content.rows.count - 1])
            }
            blocks[last].content = .table(content)
        }

        // The words of a part in HTML show with no form. A comment and a part with only marks show
        // nothing.
        private mutating func addHTML(_ part: AttributedString) {
            let words = String(part.characters)
                .replacing(/<!--(?s:.*?)-->/, with: "")
                .replacing(/<[^>]*>/, with: "")
                .split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            if !words.isEmpty {
                blocks.append(Block(id: firstID + blocks.count, content: .text(AttributedString(words.joined(separator: "\n")))))
            }
        }
    }

    // True for "[x] ", false for "[ ] " and nil for each other text.
    private static func task(_ text: AttributedString) -> Bool? {
        switch String(text.characters.prefix(4)).lowercased() {
        case "[x] ": true
        case "[ ] ": false
        default: nil
        }
    }

    // Only the parts that the view uses stay: bold, italic, code, a line through the words and a
    // link. An image shows its description.
    private static func inline(_ part: AttributedString) -> AttributedString {
        var result = AttributedString()
        for run in part.runs {
            let intent = run.inlinePresentationIntent ?? []
            if intent.contains(.inlineHTML) || intent.contains(.blockHTML) {
                if String(part[run.range].characters).lowercased().hasPrefix("<br") {
                    result += AttributedString("\n")
                }
                continue
            }
            var words = AttributedString(String(part[run.range].characters))
            let kept = intent.intersection([.emphasized, .stronglyEmphasized, .code, .strikethrough])
            if !kept.isEmpty {
                words.inlinePresentationIntent = kept
            }
            words.link = run.link.flatMap { ["http", "https", "mailto"].contains($0.scheme?.lowercased()) ? $0 : nil }
            result += words
        }
        return result
    }
}
