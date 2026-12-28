import HavenClient
import HavenCore
import SwiftUI

// The menu bar of iPadOS and the keys of a hardware keyboard. The keys are those of Portal for the
// Mac. A locked Portal gets none of them: the lock screen covers its windows, but not the menu bar.
struct PadCommands: Commands {
    let model: PhoneModel
    let lock: AppLock
    // The window that has the keyboard. Nil while Portal has no such window.
    @FocusedValue(PhoneNavigation.self) private var navigation
    @FocusedValue(ListQuestions.self) private var questions
    @FocusedValue(\.padSidebarSwitch) private var sidebarSwitch

    private var isOff: Bool {
        lock.isLocked || model.havens.isEmpty || navigation == nil
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Session…") {
                questions?.newSession = model.havenForANewSession.map { NewSessionRequest(haven: $0) }
            }
            .keyboardShortcut("n")
            .disabled(isOff || model.havenForANewSession == nil)
        }
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") {
                navigation?.tab = .settings
            }
            .keyboardShortcut(",")
            .disabled(isOff)
        }
        CommandGroup(replacing: .sidebar) {
            Button("Overview") {
                navigation?.showTheList()
            }
            .keyboardShortcut("0")
            .disabled(isOff)
            Button(sidebarSwitch?.sidebarShows == false ? "Show Sidebar" : "Hide Sidebar") {
                sidebarSwitch?.change()
            }
            .keyboardShortcut("s", modifiers: [.command, .control])
            .disabled(isOff || sidebarSwitch == nil)
        }
        CommandGroup(before: .windowArrangement) {
            Button("Show Next Session") { show(.next) }
                .keyboardShortcut(.downArrow)
                .disabled(isOff)
            Button("Show Previous Session") { show(.previous) }
                .keyboardShortcut(.upArrow)
                .disabled(isOff)
        }
    }

    // The rows of the sidebar from top to bottom. A collapsed place shows no session.
    private func show(_ step: SidebarStep) {
        let listed = model.listed
        let rows = SidebarRows(
            listed.all.map { haven in
                let hidesTheProjects = listed.hasMoreHavens && listed.own.contains(haven) && model.collapsedHavens.contains(haven.id)
                guard !hidesTheProjects, let portal = model.portals[haven.id] else {
                    return (haven: haven.id, sessions: [])
                }
                return (haven: haven.id, sessions: portal.snapshot.sidebarSessions(collapsed: portal.collapsedProjects))
            }
        )
        let current = navigation?.shownSession.map { SidebarRows<UUID>.Row(haven: $0.haven, session: $0.session) }
        if let row = rows.row(step, from: current) {
            navigation?.show(SessionRoute(haven: row.haven, session: row.session))
        }
    }
}
