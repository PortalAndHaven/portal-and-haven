import HavenClient
import HavenCore
import HavenLink
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    // A type of this app only, so a drop on a terminal or in a different app types nothing. The
    // Info.plist of Portal for the Mac declares it.
    nonisolated static let portalSession = UTType(exportedAs: "\(Bundle.main.bundleIdentifier ?? "nl.roodfruit.portal").session")
}

// A session that the user drags in the sidebar. A session runs on one Mac, so a drop on a place of
// a different Haven does nothing (decision of 2026-12-05).
struct DraggedSession: Codable, Transferable {
    let haven: String
    let session: SessionID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .portalSession)
    }
}

// The place where a drop puts a session: a project, a group of it, or the place of a session.
struct SessionDropPlace {
    let project: UUID
    let group: UUID?
    // The session before which the dropped session goes. Nil for the end of the place.
    var before: SessionID?
}

// The mark of a drop in the drawings "Session · Mac · Drag to group", "· Drag to project" and
// "· Drag to position": a frame around a project or a group, or a line above a session.
enum SessionDropMark {
    case frame
    case line(indent: CGFloat)
}

extension View {
    func sessionDrop(on place: SessionDropPlace, mark: SessionDropMark, slot: HavenSlot) -> some View {
        modifier(SessionDropTarget(place: place, mark: mark, slot: slot))
    }

    func sessionDrag(_ session: SessionSummary, slot: HavenSlot) -> some View {
        draggable(DraggedSession(haven: slot.key, session: session.id)) {
            DragImage(session: session)
        }
    }
}

private struct SessionDropTarget: ViewModifier {
    @Environment(PortalModel.self) private var model
    let place: SessionDropPlace
    let mark: SessionDropMark
    let slot: HavenSlot
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if isTargeted {
                    markView
                        .allowsHitTesting(false)
                }
            }
            .dropDestination(for: DraggedSession.self) { items, _ in
                drop(items)
            } isTargeted: { targeted in
                isTargeted = targeted && model.knowsGroups
            }
    }

    @ViewBuilder private var markView: some View {
        switch mark {
        case .frame:
            RoundedRectangle(cornerRadius: 6)
                .fill(Palette.selectedRow)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.accent, lineWidth: 2))
        case .line(let indent):
            HStack(spacing: 0) {
                Circle()
                    .strokeBorder(Palette.accent, lineWidth: 2)
                    .frame(width: 6, height: 6)
                Rectangle()
                    .fill(Palette.accent)
                    .frame(height: 2)
            }
            .padding(.leading, indent)
            .padding(.trailing, 8)
            .offset(y: -3)
        }
    }

    private func drop(_ items: [DraggedSession]) -> Bool {
        guard model.knowsGroups, let item = items.first, item.haven == slot.key, let session = model.snapshot.session(item.session), !session.isEnded else {
            return false
        }
        model.move(session, to: place.project, group: place.group, before: place.before)
        return true
    }
}

// The row that follows the pointer, as in the drawings.
private struct DragImage: View {
    let session: SessionSummary

    var body: some View {
        HStack(spacing: 8) {
            StateIcon(session: session)
            Text(session.displayName)
                .font(.system(size: 13))
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(Palette.windowBackground, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.separator))
        .opacity(0.9)
    }
}
