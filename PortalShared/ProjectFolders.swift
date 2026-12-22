import Foundation
import HavenClient
import HavenLink
import HavenWire

// The parts of "Add project" and of the questions about a project that Portal for the Mac and
// Portal for the iPhone share.

extension LinkFolders {
    // One step of the path above the list of folders.
    struct Crumb: Identifiable {
        let name: String
        let path: String

        var id: String { path }
    }

    var parentPath: String {
        let parent = URL(filePath: path).deletingLastPathComponent().path(percentEncoded: false)
        return parent.count > 1 && parent.hasSuffix("/") ? String(parent.dropLast()) : parent
    }

    func path(of child: String) -> String {
        path == "/" ? "/\(child)" : "\(path)/\(child)"
    }

    // The steps from the home folder to this folder. A folder outside the home folder starts
    // at the top folder of the Mac.
    var crumbs: [Crumb] {
        let isInHome = path == home || path.hasPrefix(home + "/")
        let start = isInHome ? home : "/"
        var result = [Crumb(name: isInHome ? "Home folder" : "Mac", path: start)]
        var step = start
        for component in path.dropFirst(start.count).split(separator: "/") {
            step = step == "/" ? "/\(component)" : "\(step)/\(component)"
            result.append(Crumb(name: String(component), path: step))
        }
        return result
    }

    // The name that Portal proposes for a project in a folder. The home folder has its own
    // project already. The top folder of the Mac has no name.
    func proposedProjectName(for folder: String) -> String {
        guard folder != home, folder != "/" else {
            return ""
        }
        return URL(filePath: folder).lastPathComponent
    }
}

extension PortalModel {
    func activeSessions(of project: Project) -> [SessionSummary] {
        snapshot.sessions.filter { $0.project == project.id && $0.isActive }
    }

    // The text of the question "Remove <project>?".
    func removalMessage(for project: Project) -> String {
        let keep = "The folder and its files stay on \(havenName)."
        let count = runningSessions(of: project).count
        switch count {
        case 0: return "The project is removed from every device. \(keep)"
        case 1: return "This ends the project's session. The project and its session are removed from every device. \(keep)"
        default: return "This ends the project's \(count) sessions. The project and its sessions are removed from every device. \(keep)"
        }
    }
}

// The second question of "Remove", when sessions of the project are active.
enum ActiveSessionsQuestion {
    static func title(for count: Int) -> String {
        count == 1 ? "1 session is still active" : "\(count) sessions are still active"
    }

    static func message(for count: Int) -> String {
        count == 1
            ? "This session ends right away, and any unfinished task stops. Changes it already made to files stay in the folder."
            : "These sessions end right away, and any unfinished task stops. Changes the sessions already made to files stay in the folder."
    }
}

// The question of "End 4 sessions…", with the text of the question above.
enum EndSessionsQuestion {
    static func title(for count: Int) -> String {
        "\(button(for: count))?"
    }

    static func button(for count: Int) -> String {
        "End \(SelectedSessionsMenu.sessions(count))"
    }

    static func message(for count: Int) -> String {
        ActiveSessionsQuestion.message(for: count)
    }
}
