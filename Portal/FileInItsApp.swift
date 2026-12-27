import AppKit
import HavenClient
import UniformTypeIdentifiers

// Opens a file that the user clicked in a terminal, as a double click in Finder does. `FileOnAMac` has
// the rule for a file that would then run.
@MainActor
enum FileInItsApp {
    // `isACopy` is true for the copy of a file of a different Mac.
    static func open(_ path: String, line: Int?, isACopy: Bool) throws {
        guard let file = FileOnAMac(at: path) else {
            throw FileOpenError.notFound
        }
        let workspace = NSWorkspace.shared
        let defaultApp = workspace.urlForApplication(toOpen: file.url)
        let info = defaultApp.map(appInfo)
        switch isACopy ? file.way(ofACopyWithDefaultApp: info) : file.way(defaultApp: info) {
        case .defaultApp:
            if let link = file.link(toLine: line, inAppWithID: defaultApp.flatMap(Bundle.init(url:))?.bundleIdentifier) {
                workspace.open(link)
            } else {
                workspace.open(file.url)
            }
        case .textApp:
            // The user can choose a terminal app for each text too.
            guard let app = workspace.urlForApplication(toOpen: .plainText), !appInfo(app).runsFiles else {
                show(file)
                return
            }
            if let link = file.link(toLine: line, inAppWithID: Bundle(url: app)?.bundleIdentifier) {
                workspace.open(link)
            } else {
                workspace.open([file.url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
            }
        case .onlyShow:
            show(file)
        }
    }

    private static func appInfo(_ app: URL) -> FileOnAMac.App {
        FileOnAMac.App(info: Bundle(url: app)?.infoDictionary ?? [:])
    }

    private static func show(_ file: FileOnAMac) {
        NSWorkspace.shared.activateFileViewerSelecting([file.url])
    }
}
