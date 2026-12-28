import HavenClient
import HavenLink
import SwiftUI

// The main window as in the designs: a sidebar panel with the window buttons inside it, and the
// session next to it. The window shows no title bar and no toolbar of macOS.
struct ContentView: View {
    @Environment(MacModel.self) private var mac
    @Environment(\.openWindow) private var openWindow
    @AppStorage(SidebarState.isHiddenKey) private var sidebarIsHidden = false
    @AppStorage(SidebarState.widthKey) private var sidebarWidth = SidebarState.idealWidth
    @State private var windowIsFullScreen = false

    var body: some View {
        Group {
            if mac.lock.isLocked {
                LockScreen()
            } else if mac.showsTheFirstStart {
                FirstStartScreen()
            } else {
                sidebarAndDetail
            }
        }
        .ignoresSafeArea()
        .background(WindowButtonPlacer(center: windowButtonCenter))
        .background(FullScreenReader(isFullScreen: $windowIsFullScreen))
        .environment(\.windowIsFullScreen, windowIsFullScreen)
        .looksForAnOlderApp(while: mac.local.isOffline)
        .designTextColors()
        .containerBackground(Palette.windowBackground, for: .window)
        // A locked Portal shows no sheet and no message. They can name a session.
        .sheet(item: sheetWhileOpen) { sheet in
            switch sheet {
            case .ofAHaven(let slot, let sheet):
                if let portal = mac.portal(slot) {
                    HavenSheet(sheet: sheet)
                        .environment(portal)
                }
            case .addAHaven:
                AddHavenSheet(mac: mac)
            case .removeHaven(let id):
                RemoveHavenSheet(haven: id)
            case .removeDevice(let removed):
                if let portal = mac.portal(removed.slot) {
                    RemoveDeviceSheet(removed: removed)
                        .environment(portal)
                }
            }
        }
        // Portal runs on after this window closes. A sheet that waits for the window would show
        // at the next opening, for a question that the user asked before.
        .onAppear {
            mac.windowChanged(isOpen: true)
        }
        .onDisappear {
            mac.windowChanged(isOpen: false)
        }
        .alert("That didn't work", isPresented: hasProblem) {
            Button("OK") {}
        } message: {
            Text(mac.problem ?? "")
        }
        #if DEBUG
        .task {
            // The launch behavior of a scene does not open its window next to this one.
            if DebugLaunch.settingsTab != nil {
                openWindow(id: SettingsWindow.id)
            }
            if DebugLaunch.showsPanelWindow {
                openWindow(id: DebugLaunch.panelWindowID)
            }
            if DebugLaunch.showsTemplatesWindow {
                openWindow(id: TemplatesWindow.id)
            }
            await DebugLaunch.apply(to: mac)
        }
        #endif
    }

    private var sidebarAndDetail: some View {
        HStack(spacing: 8) {
            if !sidebarIsHidden {
                Sidebar()
                    .frame(width: sidebarWidth)
                    .background(Palette.sidebarBackground)
                    .clipShape(.rect(cornerRadius: 14))
                    // The line is on the edge of the panel as in the design: half of it is outside.
                    .overlay {
                        RoundedRectangle(cornerRadius: 14).stroke(Palette.separator)
                    }
            }

            detail
        }
        .padding(8)
        .overlay(alignment: .leading) {
            SidebarEdge(shownWidth: sidebarIsHidden ? 0 : sidebarWidth, onDrag: dragSidebar)
                .frame(width: 8)
                .padding(.leading, sidebarIsHidden ? 0 : 8 + sidebarWidth)
                // The edge starts below the toolbar. A drag at the height of the toolbar moves the
                // window, as in a window with a toolbar of macOS.
                .padding(.top, 60)
                .padding(.bottom, 8)
        }
    }

    private var windowButtonCenter: CGPoint {
        if mac.lock.isLocked {
            return WindowButtons.centerOnTheLockScreen
        }
        if mac.showsTheFirstStart {
            return WindowButtons.centerOnTheFirstStart
        }
        return sidebarIsHidden ? WindowButtons.centerInTheToolbar : WindowButtons.centerInTheSidebar
    }

    private var sheetWhileOpen: Binding<WindowSheet?> {
        Binding(get: { mac.lock.isLocked ? nil : mac.sheet }, set: { mac.sheet = $0 })
    }

    @ViewBuilder private var detail: some View {
        let portal = mac.activePortal
        if mac.screen == .overview {
            OverviewScreen()
        } else if mac.screen == .havens {
            HavensScreen()
        } else if let session = portal.selectedSession {
            SessionDetail(session: session)
                .environment(portal)
                .id("\(mac.active.key)-\(session.id)")
        } else {
            EmptyDetail()
                .environment(portal)
                .id(mac.active.key)
        }
    }

    private var hasProblem: Binding<Bool> {
        Binding(get: { mac.problem != nil && !mac.lock.isLocked }, set: { if !$0 { mac.problem = nil } })
    }

    // Below half of the smallest width the sidebar hides, as in a split view of macOS.
    private func dragSidebar(to wanted: Double) {
        sidebarIsHidden = wanted < SidebarState.minimumWidth / 2
        if !sidebarIsHidden {
            sidebarWidth = min(max(wanted, SidebarState.minimumWidth), SidebarState.maximumWidth)
        }
    }
}

// The sheets of one Haven.
private struct HavenSheet: View {
    let sheet: PortalSheet

    var body: some View {
        switch sheet {
        case .newSession(let project, let group, let template): NewSessionSheet(project: project, group: group, template: template)
        case .addProject: AddProjectSheet()
        case .renameProject(let project): RenameProjectSheet(project: project)
        case .renameSession(let session): RenameSessionSheet(session: session)
        case .shareSession(let session): ShareSessionSheet(session: session)
        case .removeProject(let project): RemoveProjectSheet(project: project)
        case .endActiveSessions(let project, let sessions): EndActiveSessionsSheet(project: project, sessions: sessions)
        case .endSession(let session): EndSessionSheet(session: session)
        case .endSessions(let sessions): EndSessionsSheet(ids: sessions)
        case .newGroup(let project, let sessions): NewGroupSheet(project: project, sessions: sessions)
        case .renameGroup(let project, let group): RenameGroupSheet(project: project, group: group)
        case .removeGroup(let project, let group): RemoveGroupSheet(project: project, group: group)
        case .endActiveGroupSessions(let group, let sessions): EndActiveGroupSessionsSheet(group: group, sessions: sessions)
        }
    }
}
