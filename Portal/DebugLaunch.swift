#if DEBUG
import AppKit
import HavenClient
import HavenLink

// Launch arguments of Portal Dev for a check of the look without a click of a person:
//
// --session-name <name>   chooses this session after the sessions arrived.
// --project-name <name>   the project of a sheet.
// --sheet <name>          opens one sheet: end-session, rename-session, rename-project,
//                         remove-project, end-active-sessions or new-session.
// --template-name <name>  the template that "New session" and the window "Templates" choose.
// --template-values <a|b> with --sheet new-session: the values of that template, in the order
//                         of its variables.
// --templates-window      shows the window "Templates".
// --ask-delete-template   with --templates-window: shows the question "Delete ...?".
// --link <text>           asks about this link, as after a click on a link in a session.
// --problem               shows the message "That didn't work".
// --collapse              closes each project of the sidebar.
// --panel-window          shows the panel of the menu bar item in a normal window. A program
//                         cannot open the real panel without a mouse click.
// --stay-connecting, --stay-empty and --sample-sessions <name>: see PortalModel.
@MainActor
enum DebugLaunch {
    static let panelWindowID = "panel-check"
    static let showsPanelWindow = CommandLine.arguments.contains("--panel-window")
    static let showsTemplatesWindow = CommandLine.arguments.contains("--templates-window")
    static let asksToDeleteATemplate = CommandLine.arguments.contains("--ask-delete-template")
    static let templateName = value(after: "--template-name")
    // The values by the number of their variable, when the numbers of the template are 1, 2
    // and so on.
    static let templateValues: [Int: String] = {
        guard let argument = value(after: "--template-values") else {
            return [:]
        }
        let values = argument.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        return Dictionary(uniqueKeysWithValues: values.enumerated().map { ($0.offset + 1, $0.element) })
    }()

    static func apply(to model: PortalModel) async {
        for _ in 0..<100 where !model.snapshot.isLoaded {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard model.snapshot.isLoaded else {
            return
        }

        let session = value(after: "--session-name").flatMap { name in
            model.snapshot.sessions.first { $0.name == name }
        }
        let project = value(after: "--project-name").flatMap { name in
            model.snapshot.projects.first { $0.name == name }
        }
        if let session {
            model.selection = session.id
        }
        if CommandLine.arguments.contains("--collapse") {
            model.collapsedProjects = Set(model.snapshot.projects.map(\.id))
        }

        switch (value(after: "--sheet"), session, project) {
        case ("end-session", let session?, _):
            model.sheet = .endSession(session)
        case ("rename-session", let session?, _):
            model.sheet = .renameSession(session)
        case ("rename-project", _, let project?):
            model.sheet = .renameProject(project)
        case ("remove-project", _, let project?):
            model.sheet = .removeProject(project)
        case ("end-active-sessions", _, let project?):
            model.sheet = .endActiveSessions(project, model.snapshot.listedSessions(of: project.id).filter { !$0.isEnded })
        case ("new-session", _, _):
            model.sheet = .newSession(project: project?.id)
        default:
            break
        }

        if let link = value(after: "--link") {
            LinkOpener.open(link, in: NSApp.windows.first { $0.isVisible && $0.canBecomeMain })
        }
        if CommandLine.arguments.contains("--problem") {
            model.problem = HavenRequestError.offline.localizedDescription
        }
    }

    private static func value(after argument: String) -> String? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: argument), index + 1 < arguments.count else {
            return nil
        }
        return arguments[index + 1]
    }
}
#endif
