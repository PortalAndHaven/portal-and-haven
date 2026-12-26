import HavenClient
import HavenLink
import Observation
import SwiftUI

// The sheets and the questions of a list of sessions: "New session", "Add project" and the changes
// of a project and of a group. The list of the iPhone and the sidebar of the iPad share them.
@Observable
final class ListQuestions {
    struct ActiveRemoval {
        let route: ProjectRoute
        let sessions: Int
    }

    var newSession: NewSessionRequest?
    var addProject: AddProjectRequest?
    var newGroup: NewGroupRequest?
    var groupToRename: GroupQuestionRoute?
    // The question "Remove <group>?".
    var groupToRemove: GroupQuestionRoute?
    // The second question, when the user ends the sessions of the group and some are active.
    var groupWithActiveSessions: GroupQuestionRoute?
    var projectToRename: ProjectRoute?
    // The question "Remove ...?".
    var projectToRemove: ProjectRoute?
    // The second question, when sessions of the project are active.
    var removalWithActiveSessions: ActiveRemoval?

    // A group with no session goes at once, because it only sorts sessions.
    func askToRemove(_ group: ProjectGroup, of project: Project, in portal: PortalModel) {
        guard !portal.sessions(of: group, in: project).isEmpty else {
            portal.askToRemove(group, of: project)
            return
        }
        groupToRemove = GroupQuestionRoute(portal: portal, project: project, group: group)
    }

    // "End the sessions" asks a second time when sessions of the group are active, as on the Mac.
    func askAboutActiveSessions(of route: GroupQuestionRoute) {
        let active = route.portal.sessions(of: route.group, in: route.project).filter(\.isActive)
        guard !active.isEmpty else {
            route.portal.remove(route.group, endsSessions: true)
            return
        }
        var withCount = route
        withCount.activeCount = active.count
        groupWithActiveSessions = withCount
    }

    // The first question names the sessions that end. With active sessions the second question
    // follows, as in Portal on the Mac.
    func confirmRemoval(of route: ProjectRoute, in portal: PortalModel) {
        let active = portal.activeSessions(of: route.project)
        guard !active.isEmpty else {
            portal.remove(route.project)
            return
        }
        removalWithActiveSessions = ActiveRemoval(route: route, sessions: active.count)
    }
}

extension View {
    // `havens` are the Havens whose failed requests give a message here. The screen of a session
    // shows the failed requests of its own Haven itself.
    func listQuestions(_ questions: ListQuestions, problemsOf havens: [UUID], open: @escaping (SessionRoute) -> Void) -> some View {
        modifier(ListQuestionsModifier(questions: questions, havens: havens, open: open))
    }
}

private struct ListQuestionsModifier: ViewModifier {
    @Environment(PhoneModel.self) private var model
    @Bindable var questions: ListQuestions
    let havens: [UUID]
    let open: (SessionRoute) -> Void

    func body(content: Content) -> some View {
        content
            .sheet(item: $questions.newSession) { request in
                NewSessionSheet(request: request, started: open)
            }
            .sheet(item: $questions.newGroup) { request in
                if let portal = model.portals[request.haven] {
                    NewGroupSheet(portal: portal, project: request.project)
                }
            }
            .sheet(item: $questions.groupToRename) { route in
                RenameGroupSheet(portal: route.portal, project: route.project, group: route.group)
            }
            .sheet(item: $questions.addProject) { request in
                AddProjectSheet(request: request)
            }
            .sheet(item: $questions.projectToRename) { route in
                if let portal = model.portals[route.haven] {
                    RenameProjectSheet(portal: portal, project: route.project)
                }
            }
            .accentBelowTheAlerts()
            .alert(questions.groupToRemove.map { GroupQuestion.removeTitle(for: $0.group) } ?? "", isPresented: isShown($questions.groupToRemove), presenting: questions.groupToRemove) { route in
                Button("Keep the sessions") {
                    route.portal.confirmRemoval(of: route.group, in: route.project, endsSessions: false)
                }
                Button("End the sessions", role: .destructive) {
                    questions.askAboutActiveSessions(of: route)
                }
                Button("Cancel", role: .cancel) {}
            } message: { route in
                Text("\(GroupQuestion.count(route.portal.sessions(of: route.group, in: route.project).count)) You can keep them in the project \(route.project.name).")
            }
            .alert(
                ActiveSessionsQuestion.title(for: questions.groupWithActiveSessions?.activeCount ?? 0),
                isPresented: isShown($questions.groupWithActiveSessions),
                presenting: questions.groupWithActiveSessions
            ) { route in
                Button("End and remove", role: .destructive) {
                    route.portal.remove(route.group, endsSessions: true)
                }
                Button("Cancel", role: .cancel) {}
            } message: { route in
                Text(ActiveSessionsQuestion.message(for: route.activeCount))
            }
            .alert("Remove \(questions.projectToRemove?.project.name ?? "this project")?", isPresented: isShown($questions.projectToRemove), presenting: questions.projectToRemove) { route in
                Button("Cancel", role: .cancel) {}
                Button("Remove", role: .destructive) {
                    if let portal = model.portals[route.haven] {
                        questions.confirmRemoval(of: route, in: portal)
                    }
                }
            } message: { route in
                Text(model.portals[route.haven]?.removalMessage(for: route.project) ?? "")
            }
            .alert(
                ActiveSessionsQuestion.title(for: questions.removalWithActiveSessions?.sessions ?? 0),
                isPresented: isShown($questions.removalWithActiveSessions),
                presenting: questions.removalWithActiveSessions
            ) { removal in
                Button("End and remove", role: .destructive) {
                    model.portals[removal.route.haven]?.remove(removal.route.project)
                }
                Button("Cancel", role: .cancel) {}
            } message: { removal in
                Text(ActiveSessionsQuestion.message(for: removal.sessions))
            }
            .alert("That didn't work", isPresented: hasProblem) {
                Button("OK") {}
            } message: {
                Text(portalWithAProblem?.problem ?? "")
            }
            .textColorInTheAlerts()
    }

    private func isShown<Value>(_ value: Binding<Value?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }

    private var portalWithAProblem: PortalModel? {
        havens.lazy.compactMap { model.portals[$0] }.first { $0.problem != nil }
    }

    private var hasProblem: Binding<Bool> {
        Binding(
            get: { portalWithAProblem != nil },
            set: { isShown in
                if !isShown {
                    portalWithAProblem?.problem = nil
                }
            }
        )
    }
}
