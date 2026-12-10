import HavenClient
import HavenLink
import SwiftUI

struct ContentView: View {
    @Environment(PortalModel.self) private var model
    @State private var columnVisibility = NavigationSplitViewVisibility.all

    var body: some View {
        @Bindable var model = model

        NavigationSplitView(columnVisibility: $columnVisibility) {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 360)
        } detail: {
            if let session = model.selectedSession {
                SessionDetail(session: session)
                    .id(session.id)
            } else {
                EmptyDetail()
            }
        }
        .designTextColors()
        .containerBackground(Palette.windowBackground, for: .window)
        .toolbar {
            // `Sidebar` removes the sidebar button of macOS. So this button shows a hidden sidebar
            // again.
            if columnVisibility == .detailOnly {
                ToolbarItem(placement: .navigation) {
                    Button {
                        columnVisibility = .all
                    } label: {
                        Icon(.panelLeft, size: 16)
                            .foregroundStyle(Palette.secondaryLabel)
                            .frame(width: 28, height: 26)
                            .contentShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .help("Show sidebar")
                    .accessibilityLabel("Show sidebar")
                }
                .sharedBackgroundVisibility(.hidden)
            }
        }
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
        .alert("Haven could not do this", isPresented: hasProblem) {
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
}
