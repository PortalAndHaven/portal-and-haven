import Foundation
import HavenCore

public struct ShellFileError: Error, Equatable, Sendable {
    // The file that Haven could not change, as the user knows it, such as "~/.zshrc".
    public let file: String
}

// The setting "Use the haven command in your terminal". The support folder of Haven gets a folder
// with a link to the haven tool in the app. One line in ~/.zprofile and one in ~/.zshrc put that
// folder on the PATH. A terminal window reads ~/.zshrc. A script or an AI tool that starts a login
// shell with no window reads only ~/.zprofile.
//
// The folder holds only this one link. So the line changes no other command.
public struct TerminalCommand: Sendable {
    // Nexus wants its line to be the last one, and it warns the user when a line comes after it.
    private static let markOfNexus = "# Added by Nexus"

    // `haven`, or `haven-dev` for Haven Dev.
    public let name: String

    private let tool: URL
    private let folder: URL
    private let home: URL
    private let mark: String

    // The command of the Haven app that runs this code. A different home folder is for a test.
    public static func standard(home: URL? = nil) -> TerminalCommand {
        TerminalCommand(
            name: HavenVariant.current.extensionName,
            app: HavenVariant.current.havenName,
            tool: Bundle.main.bundleURL.appending(path: "Contents/Helpers/haven", directoryHint: .notDirectory),
            folder: (home ?? HavenPaths.standard().support).appending(path: "bin", directoryHint: .isDirectory),
            home: home ?? FileManager.default.homeDirectoryForCurrentUser
        )
    }

    init(name: String, app: String, tool: URL, folder: URL, home: URL) {
        self.name = name
        self.tool = tool
        self.folder = folder
        self.home = home
        mark = "# Added by \(app) (Settings > Advanced > Command line)"
    }

    private var files: [String] { [".zprofile", ".zshrc"] }

    private var link: URL {
        folder.appending(path: name, directoryHint: .notDirectory)
    }

    var line: String {
        "export PATH=\"\(Self.inDoubleQuotes(folder, home: home)):$PATH\" \(mark)"
    }

    // The user can remove one of the two lines. The command still works in a part of the terminals
    // then, so the setting stays on.
    public var isOn: Bool {
        files.contains { file in
            (try? text(of: file)).map(hasTheLine) ?? false
        }
    }

    // When one of the files does not take the line, the other one loses it again.
    public func turnOn() throws(ShellFileError) {
        do {
            try writeTheLink()
        } catch {
            throw ShellFileError(file: shownPath(of: link))
        }
        do {
            for file in files {
                try change(file, adding)
            }
        } catch {
            try? turnOff()
            throw error
        }
    }

    public func turnOff() throws(ShellFileError) {
        for file in files {
            try change(file, removing)
        }
        try? FileManager.default.removeItem(at: link)
    }

    // The Haven app can move to a different folder.
    public func bringUpToDate() {
        if isOn {
            try? writeTheLink()
        }
    }

    private func writeTheLink() throws {
        let manager = FileManager.default
        let path = link.path(percentEncoded: false)
        let target = tool.path(percentEncoded: false)
        guard (try? manager.destinationOfSymbolicLink(atPath: path)) != target else {
            return
        }
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        try? manager.removeItem(at: link)
        try manager.createSymbolicLink(atPath: path, withDestinationPath: target)
    }

    // MARK: - The line

    private func hasTheLine(_ text: String) -> Bool {
        text.contains(mark)
    }

    private func adding(to text: String) -> String {
        guard !hasTheLine(text) else {
            return text
        }
        var lines = text.components(separatedBy: "\n")
        // The part after the last new line is empty, unless the last line has no end.
        if lines.last?.isEmpty == true {
            lines.removeLast()
        }
        let lastOther = lines.lastIndex { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.contains(Self.markOfNexus) }
        let firstOfNexus = lines[((lastOther ?? -1) + 1)...].firstIndex { $0.contains(Self.markOfNexus) }
        lines.insert(line, at: firstOfNexus ?? lines.endIndex)
        return lines.joined(separator: "\n") + "\n"
    }

    private func removing(from text: String) -> String {
        guard hasTheLine(text) else {
            return text
        }
        return text.components(separatedBy: "\n").filter { !$0.contains(mark) }.joined(separator: "\n")
    }

    // MARK: - The files

    private func shownPath(of file: URL) -> String {
        file.path(percentEncoded: false).replacingOccurrences(of: Self.path(of: home), with: "~")
    }

    // A shell file can be a link into a folder of dotfiles. The change goes to that file, so the
    // link stays.
    private func target(_ file: String) -> URL {
        home.appending(path: file, directoryHint: .notDirectory).resolvingSymlinksInPath()
    }

    private func text(of file: String) throws -> String {
        let target = target(file)
        guard FileManager.default.fileExists(atPath: target.path(percentEncoded: false)) else {
            return ""
        }
        return try String(contentsOf: target, encoding: .utf8)
    }

    // The file keeps its permissions. A file that the user protected stays as it is.
    private func change(_ file: String, _ change: (String) -> String) throws(ShellFileError) {
        do {
            let before = try text(of: file)
            let after = change(before)
            guard after != before else {
                return
            }
            let manager = FileManager.default
            let target = target(file)
            let path = target.path(percentEncoded: false)
            let exists = manager.fileExists(atPath: path)
            guard !exists || manager.isWritableFile(atPath: path) else {
                throw CocoaError(.fileWriteNoPermission)
            }
            let permissions = exists ? try manager.attributesOfItem(atPath: path)[.posixPermissions] : 0o644
            try Data(after.utf8).write(to: target, options: .atomic)
            if let permissions {
                try manager.setAttributes([.posixPermissions: permissions], ofItemAtPath: path)
            }
        } catch {
            throw ShellFileError(file: "~/\(file)")
        }
    }

    // MARK: - The path in the line

    private static func path(of folder: URL) -> String {
        let path = folder.path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    // A folder in the home folder starts with $HOME. So the line still works after a move to a
    // different Mac.
    private static func inDoubleQuotes(_ folder: URL, home: URL) -> String {
        let path = path(of: folder)
        let start = "\(Self.path(of: home))/"
        let isInHome = path.hasPrefix(start)
        let rest = isInHome ? String(path.dropFirst(start.count)) : path
        let escaped = rest.map { "\\\"$`".contains($0) ? "\\\($0)" : String($0) }.joined()
        return isInHome ? "$HOME/\(escaped)" : escaped
    }
}
