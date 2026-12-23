import HavenClient
import SwiftUI

// The screen "Session · iPhone · File · Table". The names of the columns stay at the top, and a wide
// table moves to the side. `scale` is the text size of the file viewer: 1 is the size of the drawing.
struct DelimitedTableView: View {
    private static let widthOfADigit: CGFloat = 9
    private static let widthsOfAColumn: ClosedRange<CGFloat> = 28...240
    // A file can have many thousand rows. The first ones give the width of a column.
    private static let measuredRows = 200

    let table: DelimitedTable
    let scale: Double
    @State private var width: CGFloat = 0
    // The widths at the scale 1.
    @State private var measured: [CGFloat] = []

    var body: some View {
        let widths = measured.map { $0 * CGFloat(scale) }
        let numberWidth = max(20, CGFloat(String(table.rows.count).count) * Self.widthOfADigit) * scale
        let needed = numberWidth + 20 + widths.reduce(0) { $0 + $1 + 20 }

        ScrollView(.horizontal) {
            ScrollView(.vertical) {
                LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                    Section {
                        ForEach(table.rows.indices, id: \.self) { index in
                            row(table.rows[index], number: index + 1, widths: widths, numberWidth: numberWidth)
                        }
                    } header: {
                        row(table.columns.map(\.name), number: nil, widths: widths, numberWidth: numberWidth)
                            .background(Palette.groupBackground)
                            .background(Palette.windowBackground)
                    }
                }
            }
            .frame(width: max(needed, width))
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onAppear {
            measured = Self.widths(of: table)
        }
    }

    private func row(_ cells: [String], number: Int?, widths: [CGFloat], numberWidth: CGFloat) -> some View {
        HStack(spacing: 20) {
            Text(verbatim: number.map(String.init) ?? "")
                .foregroundStyle(Palette.tertiaryLabel)
                .frame(width: numberWidth, alignment: .trailing)
            ForEach(widths.indices, id: \.self) { column in
                Text(verbatim: cells.indices.contains(column) ? Self.inOneLine(cells[column]) : "")
                    .foregroundStyle(Palette.label)
                    .frame(width: widths[column], alignment: table.columns[column].isAtTheRight ? .trailing : .leading)
            }
        }
        .font(.system(size: 14 * scale, weight: number == nil ? .semibold : .regular))
        .monospacedDigit()
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 36 * scale)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Palette.separator)
                .frame(height: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(number == nil ? .isHeader : [])
    }

    private static func widths(of table: DelimitedTable) -> [CGFloat] {
        let font = UIFont.monospacedDigitSystemFont(ofSize: 14, weight: .regular)
        let fontOfTheNames = UIFont.monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
        return table.columns.indices.map { column in
            let cells = table.rows.prefix(measuredRows).lazy.map { $0.indices.contains(column) ? inOneLine($0[column]) : "" }
            let widest = cells.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
            let name = (table.columns[column].name as NSString).size(withAttributes: [.font: fontOfTheNames]).width
            return min(max(widest, name, widthsOfAColumn.lowerBound), widthsOfAColumn.upperBound).rounded(.up) + 1
        }
    }

    private static func inOneLine(_ cell: String) -> String {
        cell.contains(where: \.isNewline) ? cell.split(whereSeparator: \.isNewline).joined(separator: " ") : cell
    }
}
