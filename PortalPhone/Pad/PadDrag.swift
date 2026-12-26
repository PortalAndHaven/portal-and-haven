import HavenClient
import HavenCore
import HavenLink
import Observation
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    // A type of this app only, so a drop on a terminal or in a different app types nothing. The
    // Info.plist of Portal declares it. Each dragged row has this type.
    nonisolated static let portalSession = UTType(exportedAs: "\(Bundle.main.bundleIdentifier ?? "nl.roodfruit.portal").session")
}

// The row that the user drags in the sidebar of the iPad, and the place below the finger. A session
// runs on one Mac, a group stays in its project and a project stays in its Haven, so a row of a
// different Haven takes no drop of them (decision of 2026-12-05). `SidebarDrop` has the rule for
// each row, for the Mac and for the iPad. A Haven goes between two Havens.
@Observable
final class PadDrag {
    // The row where the drag started.
    nonisolated enum Item: Codable, Equatable, Sendable {
        case session(SessionID)
        case group(UUID)
        case project(UUID)
        // The row of the Haven itself, with all rows below it.
        case haven

        var dragged: SidebarDrop.Dragged? {
            switch self {
            case .session(let id): .sessions([id])
            case .group(let id): .group(id)
            case .project(let id): .project(id)
            case .haven: nil
            }
        }
    }

    private struct Running: Equatable {
        let haven: UUID
        let item: Item
        let session: DragSession.ID
    }

    private enum Drop: Equatable {
        case inTheHaven(SidebarDrop)
        // The dragged Haven goes before this one, or to the end of the sidebar.
        case haven(before: UUID?)
    }

    private struct Target: Equatable {
        let haven: UUID
        // Nil for the row of the Haven itself.
        let row: SidebarDrop.Row?
        // Nil when the row takes no drop of the dragged row.
        let drop: Drop?
    }

    // One row of the sidebar that a finger can be over.
    struct Place {
        let haven: UUID
        // Nil for the row of the Haven itself, and then with no project.
        var row: SidebarDrop.Row?
        var project: UUID?
        // The rows below the row of the project, as the sidebar shows them.
        var rows: [ListedRow] = []
    }

    private let model: PhoneModel
    private var running: Running?
    private var target: Target?

    init(model: PhoneModel) {
        self.model = model
    }

    func started(_ item: Item, in haven: UUID, session: DragSession.ID) {
        running = Running(haven: haven, item: item, session: session)
        target = nil
    }

    // The end of a drag, also with no drop or outside the rows. A new drag can start before the
    // image of the old one is back at its row, and that drag stays.
    func ended(_ session: DragSession.ID) {
        if running?.session == session {
            running = nil
            target = nil
        }
    }

    // The finger is over a row at `height`: 0 is the top edge of the row and 1 is its bottom edge.
    // True when the row takes the drop there.
    @discardableResult
    func isOver(_ place: Place, at height: Double) -> Bool {
        guard running != nil else {
            return false
        }
        let now = Target(haven: place.haven, row: place.row, drop: drop(on: place, at: height))
        // The finger reports each small move. A view must draw again only for a new place.
        if target != now {
            target = now
        }
        return now.drop != nil
    }

    func left(_ place: Place) {
        if target?.haven == place.haven, target?.row == place.row {
            target = nil
        }
    }

    // True when the drop sent a request to Haven or moved a Haven.
    func dropped(on place: Place, at height: Double) -> Bool {
        let drop = drop(on: place, at: height)
        let moved = running?.haven
        running = nil
        target = nil
        switch drop {
        case .inTheHaven(let drop):
            model.portals[place.haven]?.perform(drop.move)
            return true
        case .haven(let next):
            if let moved {
                model.moveHaven(moved, before: next)
            }
            return true
        case nil:
            return false
        }
    }

    private func drop(on place: Place, at height: Double) -> Drop? {
        guard let running else {
            return nil
        }
        guard let dragged = running.item.dragged else {
            return dropOfAHaven(running.haven, on: place, at: height)
        }
        // A Haven with no connection can move nothing.
        guard let row = place.row, let project = place.project, running.haven == place.haven, let portal = model.portals[place.haven], portal.isConnected else {
            return nil
        }
        return portal.snapshot.drop(of: dragged, on: row, at: height, of: project, rows: place.rows).map { .inTheHaven($0) }
    }

    // The row of a Haven and the rows below it are one block. The top half of the block puts the
    // dragged Haven above it, and the bottom half below it. A Haven with no connection moves too,
    // because Portal keeps this order itself.
    private func dropOfAHaven(_ dragged: UUID, on place: Place, at height: Double) -> Drop? {
        guard dragged != place.haven else {
            return nil
        }
        let rows = rows(of: place.haven)
        let index = place.row.map { rows.firstIndex(of: $0).map { $0 + 1 } ?? rows.count } ?? 0
        guard (Double(index) + height) / Double(rows.count + 1) >= 0.5 else {
            return .haven(before: place.haven)
        }
        return .haven(before: model.havens.map(\.id).drop { $0 != place.haven }.dropFirst().first { $0 != dragged })
    }

    private func rows(of haven: UUID) -> [SidebarDrop.Row] {
        guard !model.collapsedHavens.contains(haven), let portal = model.portals[haven] else {
            return []
        }
        return portal.snapshot.sidebarRows(collapsed: portal.collapsedProjects)
    }

    // MARK: - What the rows show

    // The line of a dragged group or project can be at a different row than the row below the finger.
    func mark(on row: SidebarDrop.Row, in haven: UUID) -> SidebarDrop.Mark? {
        guard let target, target.haven == haven, case .inTheHaven(let drop) = target.drop else {
            return nil
        }
        switch drop.mark {
        case .frame(let marked), .line(let marked, _, _), .lineOfAProject(let marked, _):
            return marked == row ? drop.mark : nil
        }
    }

    // The line for the place of a dragged Haven: above the row of the next Haven, or below the last
    // row of the sidebar. The row of a Haven has no `row`.
    func lineOfAHaven(on row: SidebarDrop.Row?, in haven: UUID) -> SidebarDrop.Edge? {
        guard case .haven(let next) = target?.drop else {
            return nil
        }
        if let next {
            return next == haven && row == nil ? .above : nil
        }
        return haven == model.havens.last?.id && row == rows(of: haven).last ? .below : nil
    }

    // True for the dragged row, and for each row below a dragged group, project or Haven.
    func isDragged(_ row: ListedRow, of project: UUID, in haven: UUID) -> Bool {
        guard let running, running.haven == haven else {
            return false
        }
        switch running.item {
        case .session(let id): return row.session?.id == id
        case .group(let id): return row.topLevelItem == .group(id)
        case .project, .haven: return isDragged(project: project, in: haven)
        }
    }

    // The same for the row of a project, and for the row of a Haven with no project.
    func isDragged(project: UUID? = nil, in haven: UUID) -> Bool {
        guard let running, running.haven == haven else {
            return false
        }
        return running.item == .haven || project.map { running.item == .project($0) } ?? false
    }
}

// Where the dot of a drop line starts in a row: for a line between two projects, for a line of the
// top level of a project, and for a line between the sessions of a group.
struct PadLineStart {
    // The dot of a line between two Havens.
    static let ofAHaven: CGFloat = 7

    let ofAProject: CGFloat
    let topLevel: CGFloat
    let inAGroup: CGFloat
}

extension View {
    // A row that the user can drag. The image follows the finger.
    func padDrag<DragImage: View>(of item: PadDrag.Item, in haven: UUID, isOn: Bool, @ViewBuilder image: () -> DragImage) -> some View {
        modifier(PadDragSource(item: item, haven: haven, isOn: isOn, image: image()))
    }

    // A row that takes a drop and shows the mark of it. The gap above the row is a part of it.
    func padDrop(on place: PadDrag.Place, lines: PadLineStart? = nil, gap: CGFloat = 0) -> some View {
        modifier(PadDropTarget(place: place, lines: lines, gap: gap))
    }
}

private struct PadDragSource<DragImage: View>: ViewModifier {
    @Environment(PadDrag.self) private var drag
    let item: PadDrag.Item
    let haven: UUID
    let isOn: Bool
    let image: DragImage

    func body(content: Content) -> some View {
        // iPadOS 26 does not tell when a drag ends with no drop. The dragged rows would stay half
        // clear. So the drags need iPadOS 27, and "Move to" of a session works on each iPad.
        if #available(iOS 27, *), isOn {
            content.onDrag {
                // The model has the dragged row. The data only gives the drag its type.
                let provider = NSItemProvider()
                provider.registerDataRepresentation(forTypeIdentifier: UTType.portalSession.identifier, visibility: .ownProcess) { [item] done in
                    done(try? JSONEncoder().encode(item), nil)
                    return nil
                }
                return provider
            } preview: {
                image
            }
            .onDragSessionUpdated { session in
                switch session.phase {
                case .initial: drag.started(item, in: haven, session: session.id)
                case .ended: drag.ended(session.id)
                default: break
                }
            }
        } else {
            content
        }
    }
}

private struct PadDropTarget: ViewModifier {
    @Environment(PadDrag.self) private var drag
    let place: PadDrag.Place
    let lines: PadLineStart?
    let gap: CGFloat

    func body(content: Content) -> some View {
        let mark = place.row.flatMap { drag.mark(on: $0, in: place.haven) }
        let edgeOfAHaven = drag.lineOfAHaven(on: place.row, in: place.haven)

        content
            .overlay {
                if let mark, let lines {
                    PadDropMark(mark: mark, lines: lines)
                        .allowsHitTesting(false)
                }
                if let edgeOfAHaven {
                    PadDropLine(edge: edgeOfAHaven, start: PadLineStart.ofAHaven, distance: 4)
                        .allowsHitTesting(false)
                }
            }
            .padding(.top, gap)
            .contentShape(Rectangle())
            // A line at the bottom edge of a row is partly over the next row.
            .zIndex(mark == nil && edgeOfAHaven == nil ? 0 : 1)
            .onDrop(of: [.portalSession], delegate: PadDropDelegate(drag: drag, place: place, top: gap))
    }
}

private struct PadDropDelegate: DropDelegate {
    let drag: PadDrag
    let place: PadDrag.Place
    let top: CGFloat

    // 0 at the top edge of the row and 1 at its bottom edge.
    private func height(of info: DropInfo) -> Double {
        min(max((info.location.y - top) / PadRowSize.height, 0), 1)
    }

    func dropEntered(info: DropInfo) {
        drag.isOver(place, at: height(of: info))
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: drag.isOver(place, at: height(of: info)) ? .move : .forbidden)
    }

    func dropExited(info: DropInfo) {
        drag.left(place)
    }

    func performDrop(info: DropInfo) -> Bool {
        drag.dropped(on: place, at: height(of: info))
    }
}

// The mark of a drop in the drawings "Session · iPad · Drag to group", "· Drag to project" and
// "· Drag to position": a frame around a project or a group, or a line between two rows.
private struct PadDropMark: View {
    let mark: SidebarDrop.Mark
    let lines: PadLineStart

    var body: some View {
        switch mark {
        case .frame:
            RoundedRectangle(cornerRadius: PadRowSize.radius)
                .fill(Palette.selectedRow)
                .overlay(RoundedRectangle(cornerRadius: PadRowSize.radius).strokeBorder(Palette.accent, lineWidth: 2))
        case .line(_, let edge, let isAtTheTopLevel):
            PadDropLine(edge: edge, start: isAtTheTopLevel ? lines.topLevel : lines.inAGroup)
        case .lineOfAProject(_, let edge):
            PadDropLine(edge: edge, start: lines.ofAProject)
        }
    }
}

private struct PadDropLine: View {
    let edge: SidebarDrop.Edge
    let start: CGFloat
    // The middle of the line is 1 point above the row below it, as in the drawings.
    var distance: CGFloat = 1

    var body: some View {
        HStack(spacing: 0) {
            Circle()
                .stroke(Palette.accent, lineWidth: 2)
                .frame(width: 6, height: 6)
            Capsule()
                .fill(Palette.accent)
                .frame(height: 2)
        }
        .padding(.leading, start)
        .padding(.trailing, 8)
        .frame(maxHeight: .infinity, alignment: edge == .above ? .top : .bottom)
        .offset(y: edge == .above ? -3 - distance : 2 + distance)
    }
}

// The image that follows the finger: the icon and the name of the dragged row.
struct PadDragImage<Mark: View>: View {
    let name: String
    var weight = Font.Weight.regular
    var color = Palette.label
    @ViewBuilder let mark: Mark

    var body: some View {
        HStack(spacing: 8) {
            mark
            Text(name)
                .font(.system(size: 15, weight: weight))
                .foregroundStyle(color)
                .lineLimit(1)
        }
        .padding(.leading, 8)
        .padding(.trailing, 12)
        .frame(height: PadRowSize.height)
        .background(Palette.windowBackground, in: RoundedRectangle(cornerRadius: PadRowSize.radius))
    }
}
