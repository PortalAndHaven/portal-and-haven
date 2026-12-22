import HavenClient
import HavenCore
import HavenLink
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    // A type of this app only, so a drop on a terminal or in a different app types nothing. The
    // Info.plist of Portal for the Mac declares it. A dragged group has this type too.
    nonisolated static let portalSession = UTType(exportedAs: "\(Bundle.main.bundleIdentifier ?? "nl.roodfruit.portal").session")
}

// The sessions or the group that the user drags in the sidebar, and the row below the pointer. A
// session runs on one Mac and a group stays in its project, so a row of a different Haven takes
// no drop (decision of 2026-12-05). `SidebarDrop` has the rule for each row.
struct SidebarDrag: Equatable {
    struct Target: Equatable {
        let slot: HavenSlot
        let row: SidebarDrop.Row
        // Nil when the row takes no drop of the dragged row.
        let drop: SidebarDrop?
    }

    let slot: HavenSlot
    // The row where the drag started. The image at the pointer shows it.
    let item: ProjectItem
    // That row, or each selected session when the row is one of them.
    let dragged: SidebarDrop.Dragged
    // The drag session of SwiftUI. Nil for a drag with no mouse, in a check.
    var session: DragSession.ID?
    var target: Target?
}

// Where the dot of a drop line starts in a row: for a line of the top level of a project, and
// for a line between the sessions of a group.
struct DropLineStart {
    let topLevel: CGFloat
    let inAGroup: CGFloat
}

extension View {
    // A row that the user can drag. The image follows the pointer.
    func sidebarDrag<DragImage: View>(of item: ProjectItem, in slot: HavenSlot, isOn: Bool = true, @ViewBuilder image: () -> DragImage) -> some View {
        modifier(DragSource(item: item, slot: slot, isOn: isOn, image: image()))
    }

    // The dragged rows, and the sessions of a dragged group, are half as clear during the drag, as
    // in the drawings "Session · Mac · Drag to position", "Session · Mac · More sessions selected ·
    // Drag" and "Group · Mac · Drag to position".
    func dimmedWhileDragged(_ row: ListedRow, in slot: HavenSlot) -> some View {
        modifier(DraggedLook(row: row, slot: slot))
    }

    // A row that takes a drop and shows the mark of it. `rows` are the rows below the row of the
    // project, as the sidebar shows them.
    func sidebarDrop(on row: SidebarDrop.Row, of project: UUID, rows: [ListedRow], in slot: HavenSlot, lines: DropLineStart) -> some View {
        modifier(DropTarget(row: row, project: project, rows: rows, slot: slot, lines: lines))
    }
}

private struct DragSource<DragImage: View>: ViewModifier {
    @Environment(MacModel.self) private var mac
    let item: ProjectItem
    let slot: HavenSlot
    let isOn: Bool
    let image: DragImage

    func body(content: Content) -> some View {
        if isOn {
            content.onDrag {
                // The model has the dragged row. The data only gives the drag its type. SwiftUI
                // can use the same data for each later drag of a row, so this function does not
                // tell when a drag starts. The drag session below tells it for each drag.
                let provider = NSItemProvider()
                provider.registerDataRepresentation(forTypeIdentifier: UTType.portalSession.identifier, visibility: .all) { [item] done in
                    done(try? JSONEncoder().encode(item), nil)
                    return nil
                }
                return provider
            } preview: {
                image
            }
            .onDragSessionUpdated { session in
                switch session.phase {
                case .initial: mac.dragStarted(item, in: slot, session: session.id)
                case .ended: mac.dragEnded(session.id)
                default: break
                }
            }
        } else {
            content
        }
    }
}

private struct DraggedLook: ViewModifier {
    @Environment(MacModel.self) private var mac
    let row: ListedRow
    let slot: HavenSlot

    func body(content: Content) -> some View {
        content.opacity(mac.isDragged(row, in: slot) ? 0.5 : 1)
    }
}

private struct DropTarget: ViewModifier {
    @Environment(MacModel.self) private var mac
    let row: SidebarDrop.Row
    let project: UUID
    let rows: [ListedRow]
    let slot: HavenSlot
    let lines: DropLineStart

    func body(content: Content) -> some View {
        let mark = mac.dropMark(on: row, in: slot)

        content
            .overlay {
                if let mark {
                    DropMark(mark: mark, lines: lines)
                        .allowsHitTesting(false)
                }
            }
            // A line at the bottom edge of a row is partly over the next row.
            .zIndex(mark == nil ? 0 : 1)
            .onDrop(of: [.portalSession], delegate: RowDropDelegate(mac: mac, row: row, project: project, rows: rows, slot: slot))
    }
}

// The mark of a drop in the drawings "Session · Mac · Drag to group", "· Drag to project" and
// "· Drag to position": a frame around a project or a group, or a line between two rows.
private struct DropMark: View {
    let mark: SidebarDrop.Mark
    let lines: DropLineStart

    var body: some View {
        switch mark {
        case .frame:
            RoundedRectangle(cornerRadius: 6)
                .fill(Palette.selectedRow)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.accent, lineWidth: 2))
        case .line(_, let edge, let isAtTheTopLevel):
            HStack(spacing: 0) {
                // The drawings draw the ring of 2 points on the edge of the circle, half outside.
                Circle()
                    .stroke(Palette.accent, lineWidth: 2)
                    .frame(width: 6, height: 6)
                Capsule()
                    .fill(Palette.accent)
                    .frame(height: 2)
            }
            .padding(.leading, isAtTheTopLevel ? lines.topLevel : lines.inAGroup)
            .padding(.trailing, 8)
            // The middle of the line is 1 point above the row below it, as in the drawings.
            .frame(maxHeight: .infinity, alignment: edge == .above ? .top : .bottom)
            .offset(y: edge == .above ? -4 : 3)
        }
    }
}

private struct RowDropDelegate: DropDelegate {
    let mac: MacModel
    let row: SidebarDrop.Row
    let project: UUID
    let rows: [ListedRow]
    let slot: HavenSlot

    // 0 at the top edge of the row and 1 at its bottom edge.
    private func height(of info: DropInfo) -> Double {
        min(max(info.location.y / SidebarRowSize.height, 0), 1)
    }

    func dropEntered(info: DropInfo) {
        mac.dragIsOver(row, at: height(of: info), of: project, rows: rows, in: slot)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let takesTheDrop = mac.dragIsOver(row, at: height(of: info), of: project, rows: rows, in: slot)
        return DropProposal(operation: takesTheDrop ? .move : .forbidden)
    }

    func dropExited(info: DropInfo) {
        mac.dragLeft(row, in: slot)
    }

    func performDrop(info: DropInfo) -> Bool {
        mac.drop(on: row, at: height(of: info), of: project, rows: rows, in: slot)
    }
}

enum SidebarRowSize {
    static let height: CGFloat = 28
}

// The image that follows the pointer: the icon and the name of the dragged row, as in the
// drawings "Session · Mac · Drag to position" and "Group · Mac · Drag to position". With more
// selected sessions it also has their number, as in the drawing "Session · Mac · More sessions
// selected · Drag".
struct SessionDragImage: View {
    let session: SessionSummary
    let count: Int

    var body: some View {
        DragImageBox {
            StateIcon(session: session, isStill: true)
            Text(session.displayName)
                .font(.system(size: 13))
                .lineLimit(1)
            if count > 1 {
                Text("\(count)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .frame(minWidth: 18, minHeight: 18)
                    .background(Palette.primaryButton, in: Capsule())
            }
        }
    }
}

struct GroupDragImage: View {
    let group: ProjectGroup

    var body: some View {
        DragImageBox {
            Icon(.layers, size: 15)
            Text(group.name)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(Palette.secondaryLabel)
    }
}

private struct DragImageBox<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 8) {
            content
        }
        .padding(.leading, 8)
        .padding(.trailing, 10)
        .frame(height: SidebarRowSize.height)
        .background(Palette.windowBackground, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.separator))
        .opacity(0.9)
    }
}

#if DEBUG
// The drag image at a fixed place of the sidebar, for a check of the look with --drag-image-at. A
// real drag shows the image at the pointer.
struct DragImageOfACheck: View {
    @Environment(MacModel.self) private var mac

    var body: some View {
        if let place = DebugLaunch.dragImagePlace, let drag = mac.drag, let snapshot = mac.portal(drag.slot)?.snapshot {
            Group {
                switch drag.item {
                case .session(let id):
                    if let session = snapshot.session(id) {
                        SessionDragImage(session: session, count: mac.sessionsToDrag(from: id, in: drag.slot).count)
                    }
                case .group(let id):
                    if let group = snapshot.group(id) {
                        GroupDragImage(group: group)
                    }
                }
            }
            .fixedSize()
            .offset(x: place.x, y: place.y)
            .allowsHitTesting(false)
        }
    }
}
#endif
