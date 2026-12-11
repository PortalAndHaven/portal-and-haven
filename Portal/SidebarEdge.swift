import AppKit
import SwiftUI

// The edge between the sidebar and the session. A drag changes the width of the sidebar. A drag
// far to the left hides the sidebar, as in a split view of macOS. With a hidden sidebar the edge
// is at the left side of the window, and a drag to the right shows the sidebar again.
//
// It is a view of AppKit and not a gesture of SwiftUI. A gesture does not start with the first
// click in a window that is not in front. The divider of a split view does.
struct SidebarEdge: NSViewRepresentable {
    // The width that the sidebar shows now: 0 while it is hidden.
    let shownWidth: Double
    // The width that the drag asks for.
    let onDrag: (Double) -> Void

    func makeNSView(context: Context) -> SidebarEdgeView {
        SidebarEdgeView()
    }

    func updateNSView(_ view: SidebarEdgeView, context: Context) {
        view.shownWidth = shownWidth
        view.onDrag = onDrag
    }
}

final class SidebarEdgeView: NSView {
    var shownWidth = 0.0
    var onDrag: (Double) -> Void = { _ in }
    private var start: (pointer: Double, width: Double)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    // The top of the edge is in the title bar area of macOS. A drag there must change the width
    // and must not move the window.
    override var mouseDownCanMoveWindow: Bool {
        false
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .columnResize)
    }

    override func mouseDown(with event: NSEvent) {
        start = (event.locationInWindow.x, shownWidth)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else {
            return
        }
        onDrag(start.width + event.locationInWindow.x - start.pointer)
    }

    override func mouseUp(with event: NSEvent) {
        start = nil
    }
}
