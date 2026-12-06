import HavenClient
import HavenLink
import SwiftUI

struct ContentView: View {
    @Environment(PortalModel.self) private var model

    var body: some View {
        @Bindable var model = model

        NavigationSplitView {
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
    }

    private var hasProblem: Binding<Bool> {
        Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })
    }
}
