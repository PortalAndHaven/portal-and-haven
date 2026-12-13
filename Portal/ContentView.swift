import HavenClient
import HavenLink
import SwiftUI

// The main window as in the designs: a sidebar panel with the window buttons inside it, and the
// session next to it. The window shows no title bar and no toolbar of macOS.
struct ContentView: View {
    @Environment(PortalModel.self) private var model
    @AppStorage(SidebarState.isHiddenKey) private var sidebarIsHidden = false
    @AppStorage(SidebarState.widthKey) private var sidebarWidth = SidebarState.idealWidth
    @State private var windowIsFullScreen = false

    var body: some View {
        @Bindable var model = model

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

            if let session = model.selectedSession {
                SessionDetail(session: session)
                    .id(session.id)
            } else {
                EmptyDetail()
            }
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
        .ignoresSafeArea()
        .background(WindowButtonPlacer(center: sidebarIsHidden ? WindowButtons.centerInTheToolbar : WindowButtons.centerInTheSidebar))
        .background(FullScreenReader(isFullScreen: $windowIsFullScreen))
        .environment(\.windowIsFullScreen, windowIsFullScreen)
        .designTextColors()
        .containerBackground(Palette.windowBackground, for: .window)
        .sheet(item: $model.sheet) { sheet in
            switch sheet {
            case .newSession(let project): NewSessionSheet(project: project)
            case .addProject: AddProjectSheet()
            case .renameProject(let project): RenameProjectSheet(project: project)
            case .renameSession(let session): RenameSessionSheet(session: session)
            case .removeProject(let project): RemoveProjectSheet(project: project)
            case .endActiveSessions(let project, let sessions): EndActiveSessionsSheet(project: project, sessions: sessions)
            case .endSession(let session): EndSessionSheet(session: session)
            }
        }
        // Portal runs on after this window closes. A sheet that waits for the window would show
        // at the next opening, for a question that the user asked before.
        .onAppear {
            model.hasWindow = true
        }
        .onDisappear {
            model.hasWindow = false
            model.sheet = nil
        }
        .alert("That didn't work", isPresented: hasProblem) {
            Button("OK") {}
        } message: {
            Text(model.problem ?? "")
        }
        #if DEBUG
        .task {
            await DebugLaunch.apply(to: model)
        }
        #endif
    }

    private var hasProblem: Binding<Bool> {
        Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })
    }

    // Below half of the smallest width the sidebar hides, as in a split view of macOS.
    private func dragSidebar(to wanted: Double) {
        sidebarIsHidden = wanted < SidebarState.minimumWidth / 2
        if !sidebarIsHidden {
            sidebarWidth = min(max(wanted, SidebarState.minimumWidth), SidebarState.maximumWidth)
        }
    }
}
