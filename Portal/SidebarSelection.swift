import AppKit
import HavenClient
import HavenCore
import HavenLink
import SwiftUI

// More selected sessions in the sidebar, as in the four drawings "Session · Mac · More sessions
// selected". `SessionSelection` has the rule of the clicks. The window keeps its session while the
// user selects.
extension MacModel {
    // A click on the row of a session. A plain click opens the session and ends the selection.
    func clicked(_ session: SessionID, in slot: HavenSlot) {
        let row = SidebarRows<HavenSlot>.Row(haven: slot, session: session)
        if modifiersOfTheClick.contains(.shift) {
            selected.clickedWithShift(row, shown: shownRow, in: sidebarRows)
            selectionClicks += 1
        } else if modifiersOfTheClick.contains(.command) {
            addOrRemove(session, in: slot)
        } else {
            select(session, in: slot)
        }
    }

    // Two fast clicks with Command add a row and remove it again. They start no rename.
    func doubleClicked(_ session: SessionID, in slot: HavenSlot) {
        if modifiersOfTheClick.isDisjoint(with: [.command, .shift]) {
            renameInTheRow(.session(session), in: slot)
        }
    }

    // A click with Command, and an action of VoiceOver.
    func addOrRemove(_ session: SessionID, in slot: HavenSlot) {
        let row = SidebarRows<HavenSlot>.Row(haven: slot, session: session)
        selected.clickedWithCommand(row, shown: shownRow, in: sidebarRows)
        selectionClicks += 1
    }

    // The selected sessions, from top to bottom. Empty while only the session of the window counts.
    var selectedRows: [SidebarRows<HavenSlot>.Row] {
        selected == SessionSelection() ? [] : selected.rows(in: sidebarRows)
    }

    func clearTheSelection() {
        if selected != SessionSelection() {
            selected.clear()
        }
    }

    // A move or an end of selected sessions also ends the selection. An action on a row that is
    // not selected leaves it.
    func selectionWasUsed(for sessions: [SessionID]) {
        if selectedRows.contains(where: { sessions.contains($0.session) }) {
            clearTheSelection()
        }
    }

    // The sessions that move with a drag of this row: each selected session when the row is one of
    // them, and else only the session of the row.
    func sessionsToDrag(from session: SessionID, in slot: HavenSlot) -> [SessionID] {
        let rows = selectedRows
        return rows.contains(SidebarRows.Row(haven: slot, session: session)) ? rows.map(\.session) : [session]
    }
}

// The menu of a right-click on one of more selected sessions, as in the drawing "Session · Mac ·
// More sessions selected · Menu".
struct SelectedSessionsMenuItems: View {
    @Environment(MacModel.self) private var mac
    @Environment(PortalModel.self) private var model
    // The session of the row that has the menu. A new group starts in its project.
    let session: SessionSummary
    let sessions: [SessionSummary]

    private struct Value: Equatable {
        let sessions: [SessionID]
        let running: [SessionID]
        let closeTitle: String?
        let endTitle: String?
        let isConnected: Bool
    }

    var body: some View {
        let menu = SelectedSessionsMenu(sessions)
        let value = Value(
            sessions: sessions.map(\.id),
            running: menu.running.map(\.id),
            closeTitle: menu.closeTitle,
            endTitle: menu.endTitle,
            isConnected: model.takesChanges
        )

        MoveMenu(title: menu.moveTitle, sessions: sessions, projectOfANewGroup: session.project)
        Steady(for: value) { value in
            if let title = value.closeTitle {
                Button(title) {
                    model.close(SelectedSessionsMenu(value.sessions.compactMap(model.snapshot.session)).ended)
                    mac.selectionWasUsed(for: value.sessions)
                }
                .disabled(!value.isConnected)
            }
            if let title = value.endTitle {
                Divider()
                Button(title, role: .destructive) { model.sheet = .endSessions(value.running) }
                    .disabled(!value.isConnected)
            }
        }
    }
}

// Takes the keyboard when the user selects a session with Command or Shift, as a list of macOS
// does. The terminal then gets no key that the user presses with the selection in mind: Return
// could answer a question of Claude Code there. Esc ends the selection. After each end of the
// selection the terminal has the keyboard again.
struct SelectionKeyboard: NSViewRepresentable {
    let mac: MacModel
    let clicks: Int
    let hasSelection: Bool

    func makeNSView(context: Context) -> SelectionKeyboardView {
        let view = SelectionKeyboardView()
        view.clicks = clicks
        view.onEscape = { [weak mac] in mac?.clearTheSelection() }
        view.onMouseDown = { [weak mac] modifiers in mac?.modifiersOfTheClick = modifiers }
        return view
    }

    func updateNSView(_ view: SelectionKeyboardView, context: Context) {
        if hasSelection, view.clicks != clicks {
            view.window?.makeFirstResponder(view)
        }
        view.clicks = clicks
        if !hasSelection, let window = view.window, window.firstResponder === view {
            window.giveTheKeyboardToTheTerminal()
        }
    }
}

final class SelectionKeyboardView: NSView {
    var clicks = 0
    var onEscape: () -> Void = {}
    var onMouseDown: (NSEvent.ModifierFlags) -> Void = { _ in }
    private var monitor: Any?

    override var acceptsFirstResponder: Bool {
        true
    }

    // The view only has the keyboard. Each click goes to the rows.
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func keyDown(with event: NSEvent) {
        guard event.charactersIgnoringModifiers == "\u{1B}" else {
            super.keyDown(with: event)
            return
        }
        onEscape()
    }

    // The sidebar goes away, for example because the user hides it. The keyboard must not go with
    // it.
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil, let window, window.firstResponder === self {
            window.giveTheKeyboardToTheTerminal()
        }
    }

    // A tap gesture of SwiftUI comes with the release of the mouse button. The user can release
    // Command just before that. So the modifier keys of the press count, as in a list of macOS.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        guard window != nil else {
            return
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            if let self, event.window === window {
                onMouseDown(event.modifierFlags)
            }
            return event
        }
    }
}
