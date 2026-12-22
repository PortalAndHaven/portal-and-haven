import Foundation

// A file on the Mac with Haven that the text of a terminal names, with the line when the text has
// one. Portal opens the file through Haven, because the path means nothing on this device.
public struct FileLink: Equatable, Sendable {
    // As the text has it: "/...", "~/..." or a path from the folder of the session.
    public let path: String
    public let line: Int?

    public init(path: String, line: Int? = nil) {
        self.path = path
        self.line = line
    }

    // A link of the terminal engine or of a program. The engine also gives a path as a link. Nil for
    // a link to something that is no file, such as a web link.
    //
    // The link of an editor, such as "txmt://open?url=file:///...", works on the Mac with the session.
    // On a different device the editor finds no file, so the link counts as a link to the file there.
    public init?(link: String, takesLinksOfEditors: Bool = true) {
        let link = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let scheme = Self.scheme(of: link) else {
            self.init(pathWithLine: link)
            return
        }
        switch scheme {
        case "http", "https", "mailto", "tel":
            return nil
        case "file", "openphpstorm":
            guard takesLinksOfEditors || scheme == "file" else {
                return nil
            }
            self.init(fileURL: link)
        default:
            guard takesLinksOfEditors else {
                return nil
            }
            self.init(editorLink: link)
        }
    }

    // The path without the folder of a session. Nil for a path that starts at such a folder. Portal on
    // the Mac with the session then has to ask Haven.
    public func fullPath(home: String) -> String? {
        if path.hasPrefix("~/") {
            return home + path.dropFirst()
        }
        return path.hasPrefix("/") ? path : nil
    }

    // A text that is only a path, with or without a line at its end.
    init?(pathWithLine text: String) {
        let (path, line) = Self.split(text)
        // A program shortens a long path with "…". No file has that path.
        guard !path.isEmpty, !path.contains("…"), !path.contains("\n") else {
            return nil
        }
        self.init(path: path, line: line)
    }

    // MARK: - Links of programs

    // "file:///Users/someone/User.php" and "file://Mac.local/Users/someone/User.php". The program
    // runs on the Mac with Haven, so the name of the Mac does not matter.
    private init?(fileURL text: String) {
        guard let start = text.range(of: "://") else {
            return nil
        }
        let rest = text[start.upperBound...]
        guard let slash = rest.firstIndex(of: "/") else {
            return nil
        }
        var path = String(rest[slash...])
        var fragment: String?
        if let hash = path.lastIndex(of: "#") {
            fragment = String(path[path.index(after: hash)...])
            path = String(path[..<hash])
        }
        self.init(pathWithLine: path.removingPercentEncoding ?? path)
        if let line = fragment.flatMap(Self.lineOfAFragment) {
            self.init(path: self.path, line: line)
        }
    }

    // "txmt://open?url=file:///Users/someone/User.php&line=12",
    // "phpstorm://open?file=/Users/someone/User.php&line=12" and
    // "vscode://file/Users/someone/User.php:12:3".
    private init?(editorLink text: String) {
        guard let parts = URLComponents(string: text) else {
            return nil
        }
        if parts.host == "file" {
            self.init(pathWithLine: parts.path)
            return
        }
        func value(_ name: String) -> String? {
            parts.queryItems?.first { $0.name == name }?.value
        }
        guard let target = value("url") ?? value("file") ?? value("path") else {
            return nil
        }
        let found: FileLink?
        if target.lowercased().hasPrefix("file://") {
            found = FileLink(fileURL: target)
        } else {
            found = target.hasPrefix("/") || target.hasPrefix("~/") ? FileLink(pathWithLine: target) : nil
        }
        guard let found else {
            return nil
        }
        self.init(path: found.path, line: value("line").flatMap { Int($0) } ?? found.line)
    }

    // Nil for a path. A path can have a colon, but no "://" and no scheme of letters before it.
    static func scheme(of text: String) -> String? {
        guard let match = text.prefixMatch(of: /([A-Za-z][A-Za-z0-9+.\-]*):(\/\/)?/) else {
            return nil
        }
        let scheme = match.1.lowercased()
        return match.2 != nil || ["mailto", "tel", "file", "ssh"].contains(scheme) ? scheme : nil
    }

    private static func lineOfAFragment(_ fragment: String) -> Int? {
        fragment.wholeMatch(of: /L?([0-9]{1,9})(-L?[0-9]+)?/).flatMap { Int($0.1) }
    }

    // MARK: - The line

    // "User.php:12", "User.php:12:3", "User.php:12-20", "User.php(12,3)" and "User.php#L12". The
    // text after a path can also have a colon at its end, as in "User.php:12: not found".
    private static func split(_ text: String) -> (path: String, line: Int?) {
        let forms = [
            /(.*?[^:]):([0-9]{1,9})(?:[:\-,][0-9]+)*:?/,
            /(.*[^(])\(([0-9]{1,9})(?:[:,][0-9]+)?\)?/,
            /(.*[^#])#L([0-9]{1,9})(?:-L?[0-9]+)?/,
        ]
        for form in forms {
            if let match = text.wholeMatch(of: form) {
                return (String(match.1), Int(match.2))
            }
        }
        return (text, nil)
    }
}
