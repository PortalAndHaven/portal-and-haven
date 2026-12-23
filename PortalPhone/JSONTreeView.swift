import HavenClient
import SwiftUI

// The screen "Session · iPhone · File · JSON". A tap opens and closes an object or a list. `scale` is
// the text size of the file viewer: 1 is the size of the drawing.
struct JSONTreeView: View {
    private static let widthOfALevel: CGFloat = 20
    // Deeper rows stay at this place, so their text keeps some room.
    private static let deepestLevel = 9
    private static let mostRowsOfAValue = 3

    let tree: JSONTree
    let scale: Double
    @State private var closed: Set<Int>
    @State private var rows: [JSONTree.Row]

    init(tree: JSONTree, scale: Double) {
        self.tree = tree
        self.scale = scale
        let closed = tree.closedAtFirst
        _closed = State(initialValue: closed)
        _rows = State(initialValue: tree.visibleRows(closed: closed))
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { row in
                    if row.end > row.id + 1 {
                        Button {
                            closed.formSymmetricDifference([row.id])
                            rows = tree.visibleRows(closed: closed)
                        } label: {
                            line(row, icon: closed.contains(row.id) ? .chevronRight : .chevronDown)
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(closed.contains(row.id) ? "Closed" : "Open")
                    } else {
                        line(row, icon: nil)
                            .accessibilityElement(children: .combine)
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func line(_ row: JSONTree.Row, icon: ImageResource?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Group {
                if let icon {
                    Icon(icon, size: 14 * scale)
                        .foregroundStyle(Palette.secondaryLabel)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2.5 * scale }
                } else {
                    Color.clear
                        .frame(height: 1)
                }
            }
            .frame(width: 14 * scale)
            Text(verbatim: row.key)
                .foregroundStyle(Palette.label)
            value(of: row)
                .lineLimit(Self.mostRowsOfAValue)
        }
        .font(.system(size: 12.6 * scale, design: .monospaced))
        .padding(.vertical, 7 * scale)
        .frame(maxWidth: .infinity, minHeight: 32 * scale, alignment: .leading)
        .padding(.leading, 12 + Self.widthOfALevel * scale * Double(min(row.level, Self.deepestLevel)))
        .padding(.trailing, 16)
        .contentShape(Rectangle())
    }

    private func value(of row: JSONTree.Row) -> Text {
        switch row.kind {
        case .string: Text(verbatim: row.value).foregroundStyle(Palette.greenText)
        case .number: Text(verbatim: row.value).foregroundStyle(Palette.warningText)
        case .word: Text(verbatim: row.value).foregroundStyle(Palette.accent)
        case .items(let count):
            Text(count == 1 ? "1 item" : "\(count) items")
                .font(.system(size: 13 * scale))
                .foregroundStyle(Palette.tertiaryLabel)
        }
    }
}
