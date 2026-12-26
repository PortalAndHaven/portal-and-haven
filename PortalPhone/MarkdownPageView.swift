import HavenClient
import SwiftUI

// The screen "Session · iPhone · File · Markdown". `scale` is the text size of the file viewer: 1 is
// the size of the drawing.
struct MarkdownPageView: View {
    @Environment(\.isNextToTheSidebar) private var isNextToTheSidebar
    let page: MarkdownPage
    let scale: Double
    @State private var width: CGFloat = 0

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(page.blocks) { block in
                    MarkdownBlockView(block: block, scale: scale, width: width)
                        .padding(.top, roomAbove(block))
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .padding(.horizontal, 20)
            .padding(.top, isNextToTheSidebar ? 28 : 10)
            .padding(.bottom, 24)
            // On the iPad a line of text as wide as the screen is too long to read.
            .frame(maxWidth: isNextToTheSidebar ? 640 * max(scale, 1) : .infinity)
            .frame(maxWidth: .infinity)
        }
        // The bar of the viewer is above, and a page that is too long goes below the home indicator.
        .contentMargins(.bottom, 24, for: .scrollContent)
    }

    // The items of a list are closer to each other than two other blocks.
    private func roomAbove(_ block: MarkdownPage.Block) -> CGFloat {
        guard block.id > 0 else {
            return 0
        }
        return block.listLevel > 0 && page.blocks[block.id - 1].listLevel > 0 ? 8 : 14
    }
}

private struct MarkdownBlockView: View {
    private static let widthOfALevel: CGFloat = 26
    private static let widthOfATask: CGFloat = 29

    let block: MarkdownPage.Block
    let scale: Double
    let width: CGFloat

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            if block.listLevel > 0 {
                marker
                    .frame(width: (isATask ? Self.widthOfATask : Self.widthOfALevel) * scale, alignment: .leading)
                    .padding(.leading, Self.widthOfALevel * scale * Double(block.listLevel - 1))
            }
            content
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(block.isQuote ? Palette.secondaryLabel : Palette.label)
        .padding(.leading, block.isQuote ? 14 : 0)
        .overlay(alignment: .leading) {
            if block.isQuote {
                Capsule()
                    .fill(Palette.tertiaryLabel)
                    .frame(width: 3)
            }
        }
    }

    private var isATask: Bool {
        if case .task = block.marker { true } else { false }
    }

    @ViewBuilder private var marker: some View {
        switch block.marker {
        case .bullet:
            Text(verbatim: "•")
                .font(.system(size: 16 * scale))
                .foregroundStyle(Palette.secondaryLabel)
                .accessibilityHidden(true)
        case .number(let number):
            Text(verbatim: "\(number).")
                .font(.system(size: 16 * scale))
                .foregroundStyle(Palette.secondaryLabel)
                .fixedSize()
        case .task(let isDone):
            Icon(isDone ? .squareCheck : .square, size: 19 * scale)
                .foregroundStyle(isDone ? Palette.accent : Palette.tertiaryLabel)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 4 * scale }
                .accessibilityHidden(false)
                .accessibilityLabel(isDone ? "Done" : "Not done")
        case nil:
            Color.clear.frame(height: 1)
        }
    }

    @ViewBuilder private var content: some View {
        switch block.content {
        case .heading(let level, let text):
            MarkdownWords(text: text, size: Self.sizeOfAHeading(level) * scale, weight: .bold, lineHeight: 1.25)
                .accessibilityAddTraits(.isHeader)
        case .text(let text):
            MarkdownWords(text: text, size: 16 * scale)
        case .code(let code, let language):
            MarkdownCode(code: code, language: language, scale: scale)
        case .table(let table):
            MarkdownTableView(table: table, scale: scale, width: width - Self.widthOfALevel * scale * Double(block.listLevel) - (block.isQuote ? 14 : 0))
        case .line:
            Rectangle()
                .fill(Palette.separator)
                .frame(height: 1)
                .padding(.vertical, 4)
                .accessibilityHidden(true)
        }
    }

    private static func sizeOfAHeading(_ level: Int) -> CGFloat {
        switch level {
        case 1: 24
        case 2: 19
        case 3: 17
        default: 16
        }
    }
}

// A text with bold and italic words, links and code. Code has a gray box around it.
private struct MarkdownWords: View {
    // A narrow space at each side of the code makes room for its box.
    private static let room = "\u{2005}"

    let text: AttributedString
    let size: CGFloat
    var weight = Font.Weight.regular
    var lineHeight = 1.4

    var body: some View {
        words
            .font(.system(size: size, weight: weight))
            .lineHeight(.multiple(factor: lineHeight))
            .textRenderer(CodeBoxes())
            .fixedSize(horizontal: false, vertical: true)
    }

    private var words: Text {
        var result = Text(verbatim: "")
        for run in text.runs {
            var part = AttributedString(text[run.range])
            guard run.inlinePresentationIntent?.contains(.code) == true else {
                result = Text("\(result)\(Text(part))")
                continue
            }
            part = AttributedString(Self.room) + part + AttributedString(Self.room)
            part.font = .system(size: size * 13 / 16, weight: weight == .regular ? .regular : .semibold, design: .monospaced)
            result = Text("\(result)\(Text(part).customAttribute(CodeInAText()))")
        }
        return result
    }
}

private struct CodeInAText: TextAttribute {}

private struct CodeBoxes: TextRenderer {
    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            for run in line where run[CodeInAText.self] != nil {
                let box = run.typographicBounds.rect.insetBy(dx: 0, dy: -1)
                context.fill(Path(roundedRect: box, cornerRadius: 5), with: .color(Palette.neutralFill))
            }
            context.draw(line)
        }
    }
}

// A long line of code moves to the side.
private struct MarkdownCode: View {
    let code: String
    let language: String?
    let scale: Double

    var body: some View {
        ScrollView(.horizontal) {
            Text(colored)
                .font(.system(size: 11.6 * scale, design: .monospaced))
                .lineHeight(.multiple(factor: 1.6))
                .fixedSize()
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .background(Palette.groupBackground, in: RoundedRectangle(cornerRadius: 8))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var colored: AttributedString {
        let text = NSMutableAttributedString(string: code)
        for token in language.flatMap({ CodeLanguage(name: $0) }).map({ CodeTokens.find(in: code, language: $0) }) ?? [] {
            text.addAttribute(.foregroundColor, value: UIColor(token.kind.color), range: NSRange(token.range))
        }
        return AttributedString(text)
    }
}

// The columns are as wide as their words, and the last one takes the rest of the width. A table that is
// wider than the page moves to the side.
private struct MarkdownTableView: View {
    private static let padding: CGFloat = 12
    private static let mostCharacters = 28
    private static let fewestCharacters = 8

    let table: MarkdownPage.Table
    let scale: Double
    let width: CGFloat

    var body: some View {
        let widths = widths
        ScrollView(.horizontal) {
            VStack(spacing: 0) {
                row(table.header, widths: widths, isHeader: true)
                ForEach(table.rows.indices, id: \.self) { index in
                    Rectangle()
                        .fill(Palette.separator)
                        .frame(height: 1)
                    row(table.rows[index], widths: widths, isHeader: false)
                }
            }
            .frame(width: widths.reduce(0, +))
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.separator)
        }
    }

    private func row(_ cells: [AttributedString], widths: [CGFloat], isHeader: Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(widths.indices, id: \.self) { column in
                MarkdownWords(text: cells.indices.contains(column) ? cells[column] : AttributedString(), size: 15 * scale, weight: isHeader ? .semibold : .regular)
                    .multilineTextAlignment(alignment(of: column).text)
                    .frame(maxWidth: .infinity, alignment: alignment(of: column).frame)
                    .padding(.horizontal, Self.padding)
                    .padding(.vertical, 8)
                    .frame(width: widths[column])
            }
        }
        .background(isHeader ? Palette.groupBackground : .clear)
        .accessibilityElement(children: .combine)
    }

    private func alignment(of column: Int) -> (text: TextAlignment, frame: Alignment) {
        switch table.columns.indices.contains(column) ? table.columns[column] : .left {
        case .left: (.leading, .leading)
        case .center: (.center, .center)
        case .right: (.trailing, .trailing)
        }
    }

    private var widths: [CGFloat] {
        let rows = [table.header] + table.rows
        let count = max(table.columns.count, 1)
        var widths = (0..<count).map { column -> CGFloat in
            let longest = rows.lazy.map { $0.indices.contains(column) ? $0[column].characters.count : 0 }.max() ?? 0
            return CGFloat(min(max(longest, Self.fewestCharacters), Self.mostCharacters)) * 8.4 * scale + 2 * Self.padding
        }
        widths[count - 1] += max(0, width - widths.reduce(0, +))
        return widths
    }
}
