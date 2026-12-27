// Only Portal for the Mac opens a file in a different app.
#if os(macOS)
import Darwin
import Foundation
import UniformTypeIdentifiers

// A file that the user clicked in the terminal, before Portal gives it to an app.
//
// The program in the session chooses the text and the target of a link, and the text can hide the
// target. A double click in Finder starts an app, runs a script in Terminal and opens an installer. So
// a click in the terminal must never do that.
public struct FileOnAMac: Equatable, Sendable {
    public enum Way: Equatable, Sendable {
        // As a double click in Finder.
        case defaultApp
        // The default app for a plain text, for a text that its own app would run.
        case textApp
        // Portal shows the file in Finder, and the user decides there.
        case onlyShow
    }

    // An app that macOS starts for a file.
    public struct App: Equatable, Sendable {
        private static let runners: Set<String> = ["org.python.pythonlauncher"]

        public let runsFiles: Bool

        init(runsFiles: Bool) {
            self.runsFiles = runsFiles
        }

        // `info` is the Info.plist of the app. A terminal app tells there that it is a shell for some
        // files: it runs them.
        public init(info: [String: Any]) {
            let types = info["CFBundleDocumentTypes"] as? [[String: Any]] ?? []
            let isAShell = types.contains { ($0["CFBundleTypeRole"] as? String)?.lowercased() == "shell" }
            let id = (info["CFBundleIdentifier"] as? String ?? "").lowercased()
            runsFiles = isAShell || Self.runners.contains(id)
        }
    }

    enum Content: Equatable, Sendable {
        case text
        case program
        case other
    }

    // The place of the file itself, when the user clicked a link to it.
    public let url: URL
    let isFolder: Bool
    let canBeRun: Bool
    let content: Content

    init(url: URL, isFolder: Bool = false, canBeRun: Bool = false, content: Content) {
        self.url = url
        self.isFolder = isFolder
        self.canBeRun = canBeRun
        self.content = content
    }

    // Nil when nothing is at that place. The first bytes are enough.
    public init?(at path: String) {
        let url = URL(filePath: path).resolvingSymlinksInPath()
        var info = stat()
        guard stat(url.path(percentEncoded: false), &info) == 0 else {
            return nil
        }
        let isFolder = info.st_mode & S_IFMT == S_IFDIR
        let isAlias = (try? url.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile) == true
        var content = Content.other
        if info.st_mode & S_IFMT == S_IFREG, let handle = try? FileHandle(forReadingFrom: url) {
            content = Self.content(of: (try? handle.read(upToCount: Self.checkedBytes)) ?? Data())
            try? handle.close()
        }
        self.init(url: url, isFolder: isFolder, canBeRun: !isFolder && info.st_mode & 0o111 != 0, content: isAlias ? .program : content)
    }

    // `app` is the default app of macOS for the file. Nil when macOS has none.
    public func way(defaultApp app: App?) -> Way {
        guard !isFolder else {
            return isOfADangerousKind ? .onlyShow : .defaultApp
        }
        switch content {
        case .program:
            return .onlyShow
        case .text:
            return canBeRun || isOfADangerousKind || app?.runsFiles != false ? .textApp : .defaultApp
        case .other:
            // On a disk of a different system, each file can have the permission to run.
            let isAProgram = canBeRun && !hasAKnownKind
            return isAProgram || isOfADangerousKind || app?.runsFiles != false ? .onlyShow : .defaultApp
        }
    }

    // For the copy of a file of a different Mac. The user did not have that file on this Mac before. So
    // only a kind that a person reads, looks at or listens to opens at once. A different text opens as a
    // plain text, because its own app could do something with it. Each other file shows in Finder.
    public func way(ofACopyWithDefaultApp app: App?) -> Way {
        let way = way(defaultApp: app)
        guard way == .defaultApp, !isOfAKindToLookAt else {
            return way
        }
        return content == .text ? .textApp : .onlyShow
    }

    // MARK: - The bytes

    private static let checkedBytes = 8192

    static func content(of start: Data) -> Content {
        // The programs of macOS, for one or for more kinds of processor, and those of Windows.
        let programs: [[UInt8]] = [
            [0xCF, 0xFA, 0xED, 0xFE], [0xCE, 0xFA, 0xED, 0xFE], [0xFE, 0xED, 0xFA, 0xCF], [0xFE, 0xED, 0xFA, 0xCE], [0xCA, 0xFE, 0xBA, 0xBE], [0xCA, 0xFE, 0xBA, 0xBF],
            [0x4D, 0x5A],
        ]
        guard !programs.contains(where: { start.starts(with: $0) }) else {
            return .program
        }
        return FileText.isText(start) ? .text : .other
    }

    // MARK: - The kind

    // macOS starts these, installs them, or opens the place that they name. The first list also works
    // for a kind that no app on this Mac declares.
    private static let dangerousExtensions: Set<String> = [
        "action", "afploc", "app", "appex", "bundle", "caction", "cdr", "command", "component", "configprofile", "dmg", "exe", "fileloc", "framework", "ftploc", "img",
        "inetloc", "ipa", "iso", "jar", "jnlp", "kext", "mailloc", "mdimporter", "mobileconfig", "mpkg", "msi", "osax", "pkg", "plugin", "prefpane", "qlgenerator", "saver",
        "scptd", "service", "shortcut", "smbloc", "sparsebundle", "sparseimage", "term", "terminal", "toast", "tool", "url", "vncloc", "wdgt", "webloc", "workflow", "xip", "xpc",
    ]
    private static let dangerousTypes: [UTType] = [
        .application, .bundle, .diskImage, .executable, .internetLocation, .systemPreferencesPane,
    ] + ["com.apple.installer-package-archive", "com.apple.terminal.settings", "com.apple.terminal.shell-script", "com.sun.java-archive"].compactMap { UTType($0) }

    private var type: UTType? {
        UTType(filenameExtension: url.pathExtension, conformingTo: isFolder ? .directory : .data)
    }

    private var isOfADangerousKind: Bool {
        guard !Self.dangerousExtensions.contains(url.pathExtension.lowercased()) else {
            return true
        }
        return type.map { type in Self.dangerousTypes.contains(where: type.conforms) } ?? false
    }

    // The documents of Microsoft Office, of OpenDocument and of iWork. A kind that can hold macros has
    // an extension of its own, such as "docm", and is not here.
    private static let officeExtensions: Set<String> = [
        "doc", "docx", "xls", "xlsx", "ppt", "pptx", "odt", "ods", "odp", "pages", "numbers", "key",
    ]

    private var isOfAKindToLookAt: Bool {
        guard !isFolder else {
            return false
        }
        guard !Self.officeExtensions.contains(url.pathExtension.lowercased()) else {
            return true
        }
        let kinds: [UTType] = [.image, .pdf, .audiovisualContent] + (content == .text ? [.text] : [])
        return type.map { type in kinds.contains(where: type.conforms) } ?? false
    }

    private var hasAKnownKind: Bool {
        !url.pathExtension.isEmpty && type?.isDynamic == false
    }

    // MARK: - TextMate

    private static let textMate = "com.macromates.textmate"

    // The link that opens the file at a line. Nil for each other app: Portal then opens the file.
    public func link(toLine line: Int?, inAppWithID id: String?) -> URL? {
        guard let line, let id = id?.lowercased(), id == Self.textMate || id.hasPrefix("\(Self.textMate).") else {
            return nil
        }
        // TextMate splits the link at each "&" and "=" before it reads the "%" codes.
        let allowed = CharacterSet.alphanumerics.intersection(CharacterSet(charactersIn: "\0"..."\u{7F}")).union(CharacterSet(charactersIn: "/-._~"))
        let path = url.path(percentEncoded: false).addingPercentEncoding(withAllowedCharacters: allowed)
        return path.flatMap { URL(string: "txmt://open?url=file://\($0)&line=\(line)") }
    }
}
#endif
