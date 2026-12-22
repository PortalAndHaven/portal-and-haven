import Foundation
import HavenCore
import HavenLink

// The sessions that the user selected in the sidebar of Portal for the Mac, to move or to end them
// at one time. It is empty while only the session of the window counts. The rule is that of a list
// of macOS: Command adds or removes one row, and Shift selects each row from the last clicked row
// to this one. The rows of the projects and of the groups are no part of it.
//
// A session runs on one Mac, so a selection has rows of one Haven. A click in a different Haven
// starts a new selection.
//
// Only a row that the sidebar shows counts. A session that left, that is in a collapsed place or
// that the search does not find must not move or end without the user seeing it. It counts again
// when its row comes back, unless the user clicked in the meantime.
public struct SessionSelection<Haven: Hashable>: Equatable {
    public typealias Row = SidebarRows<Haven>.Row

    private var selected: Set<Row> = []
    // The last row that the user clicked. A click with Shift starts there and leaves it as it is,
    // so a second click with Shift only changes the end.
    private var start: Row?
    // The rows that were selected before the first click with Shift. They stay.
    private var beforeTheRange: Set<Row> = []

    public init() {}

    // The selected rows that the sidebar shows, from top to bottom.
    public func rows(in list: SidebarRows<Haven>) -> [Row] {
        selected.isEmpty ? [] : list.rows.filter(selected.contains)
    }

    // A click with Command. `shown` is the session of the window: the first click starts from it.
    // It is nil while the window shows a different screen, and the clicked row is then the first.
    public mutating func clickedWithCommand(_ row: Row, shown: Row?, in list: SidebarRows<Haven>) {
        var rows = visibleRows(ofTheHavenOf: row, in: list)
        if rows.isEmpty, let shown = visible(shown, ofTheHavenOf: row, in: list) {
            rows = [shown]
        }
        rows.formSymmetricDifference([row])
        start = row
        beforeTheRange = rows
        take(rows, shown: shown)
    }

    // A click with Shift. Without a clicked row before it, the session of the window is the start.
    // Without that one too, the clicked row is alone and is the start of the next click.
    public mutating func clickedWithShift(_ row: Row, shown: Row?, in list: SidebarRows<Haven>) {
        let rows = visibleRows(ofTheHavenOf: row, in: list)
        if visible(start, ofTheHavenOf: row, in: list) == nil {
            start = rows.isEmpty ? visible(shown, ofTheHavenOf: row, in: list) ?? row : row
            beforeTheRange = rows
        }
        beforeTheRange.formIntersection(list.rows)
        guard let start, let first = list.rows.firstIndex(of: start), let last = list.rows.firstIndex(of: row) else {
            return
        }
        let range = list.rows[min(first, last)...max(first, last)]
        take(beforeTheRange.union(range), shown: shown)
    }

    public mutating func clear() {
        self = SessionSelection()
    }

    // The session of the window alone is no selection of the user.
    private mutating func take(_ rows: Set<Row>, shown: Row?) {
        guard !rows.isEmpty, rows != shown.map({ [$0] }) else {
            clear()
            return
        }
        selected = rows
    }

    private func visibleRows(ofTheHavenOf row: Row, in list: SidebarRows<Haven>) -> Set<Row> {
        Set(rows(in: list).filter { $0.haven == row.haven })
    }

    private func visible(_ other: Row?, ofTheHavenOf row: Row, in list: SidebarRows<Haven>) -> Row? {
        other.flatMap { $0.haven == row.haven && list.rows.contains($0) ? $0 : nil }
    }
}
