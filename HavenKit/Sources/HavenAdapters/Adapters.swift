import Foundation
import HavenCore
import os

public enum AdapterState: Equatable, Sendable {
    // The shell of the user does not know the program of the tool.
    case toolNotFound
    // The tool is on the Mac and does not have the extension of this Haven.
    case off
    case on
    // The tool could not list its extensions, or the shell gave no answer in its time or did not start. A
    // start file of the shell that waits for the user does this.
    case unknown
}

// The adapters of this Haven and the work that connects a tool to it.
//
// Haven keeps a copy of the extension of a tool in its own support folder and gives that folder
// to the install command of the tool. The tool loads the extension from that folder each time.
// The folder of the Haven app is no good place for it: an update or a move of the app changes
// that path, and Haven and Haven Dev need an extension with a different name each.
public struct Adapters: Sendable {
    private static let log = Logger(subsystem: HavenIdentifiers.haven, category: "adapters")

    private static let checkTime: TimeInterval = 20
    // The install command of a tool can get files from the internet.
    private static let changeTime: TimeInterval = 120
    // The status of a shell for a command that it does not know.
    private static let commandNotFound: Int32 = 127
    // The status of the check command of Haven for a tool without the extension. A shell that cannot run
    // the command ends with 1 or 2, so this is a different one.
    private static let extensionNotFound: Int32 = 3
    private static let noAnswer: Int32 = 4

    public let all: [Adapter]

    private let copies: URL
    private let marks: ExtensionMarks
    private let shell: LoginShell
    private let checkTime: TimeInterval
    private let changes = ChangesInTurn()

    // The adapters in the Haven app that runs this code.
    public static func standard() -> Adapters {
        let resources = Bundle.main.resourceURL ?? Bundle.main.bundleURL
        return Adapters(
            folder: resources.appending(path: "Adapters", directoryHint: .isDirectory),
            copies: HavenPaths.standard().extensions,
            marks: ExtensionMarks(
                haven: HavenVariant.current.extensionName,
                tool: Bundle.main.bundleURL.appending(path: "Contents/Helpers/haven", directoryHint: .notDirectory)
            ),
            shell: LoginShell()
        )
    }

    init(folder: URL, copies: URL, marks: ExtensionMarks, shell: LoginShell, checkTime: TimeInterval = Self.checkTime) {
        all = Adapter.all(in: folder)
        self.copies = copies
        self.marks = marks
        self.shell = shell
        self.checkTime = checkTime
    }

    // The state of each tool, by its id. The checks run at the same time, so a slow tool does not hold up
    // the others.
    public func states() async -> [String: AdapterState] {
        await withTaskGroup(of: (String, AdapterState).self) { group in
            for adapter in all {
                group.addTask { (adapter.id, await state(of: adapter)) }
            }
            return await group.reduce(into: [:]) { states, answer in
                states[answer.0] = answer.1
            }
        }
    }

    public func state(of adapter: Adapter) async -> AdapterState {
        // Haven writes its copy before it gives a tool the extension. So without a copy, an extension with the
        // same name is one of the user, and Haven leaves it alone.
        let check = hasACopy(of: adapter)
            ? "\(command(adapter.definition.check, of: adapter)); case $? in 0) exit 0 ;; 1) exit \(Self.extensionNotFound) ;; esac; exit \(Self.noAnswer)"
            : "exit \(Self.extensionNotFound)"
        // The command gives its own status for each answer. A shell that cannot run the command
        // gives a different status, and that is no answer.
        let result = await shell.run(
            "command -v \(adapter.definition.program) >/dev/null 2>&1 || exit \(Self.commandNotFound); \(check)",
            timeout: checkTime
        )
        switch result.status {
        case 0:
            return .on
        case Self.extensionNotFound:
            return .off
        case Self.commandNotFound:
            return .toolNotFound
        default:
            Self.log.error("The check of \(adapter.id, privacy: .public) gave no answer. \(result.statusText, privacy: .public) \(result.output, privacy: .private)")
            return .unknown
        }
    }

    // Gives the tool the extension. The state after it tells if that worked: the commands of a
    // tool give no status that Haven can trust for each case.
    public func turnOn(_ adapter: Adapter) async -> AdapterState {
        await changes.run(for: adapter.id) { await install(adapter) }
    }

    private func install(_ adapter: Adapter) async -> AdapterState {
        do {
            try ExtensionCopy(of: adapter, marks: marks).write(to: copy(of: adapter))
        } catch {
            Self.log.error("Haven cannot write the extension for \(adapter.id, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return await state(of: adapter)
        }

        let result = await shell.run(command(adapter.definition.install, of: adapter), timeout: Self.changeTime)
        let state = await state(of: adapter)
        if state != .on {
            Self.log.error("\(adapter.id, privacy: .public) did not take the extension. \(result.statusText, privacy: .public) \(result.output, privacy: .private)")
        } else if result.status == 0 {
            removeTheMark(of: adapter)
        }
        if state == .off {
            forget(adapter)
        }
        return state
    }

    // The background program offers a tool while the copy is there. So a tool that surely does not have the
    // extension keeps no copy.
    private func forget(_ adapter: Adapter) {
        try? FileManager.default.removeItem(at: copy(of: adapter))
        removeTheMark(of: adapter)
    }

    public func turnOff(_ adapter: Adapter) async -> AdapterState {
        await changes.run(for: adapter.id) { await remove(adapter) }
    }

    private func remove(_ adapter: Adapter) async -> AdapterState {
        let result = await shell.run(command(adapter.definition.remove, of: adapter), timeout: Self.changeTime)
        let state = await state(of: adapter)
        // Without an answer of the check, the tool can still load the copy.
        guard state == .off || state == .toolNotFound else {
            Self.log.error("\(adapter.id, privacy: .public) still has the extension. \(result.statusText, privacy: .public) \(result.output, privacy: .private)")
            return state
        }
        forget(adapter)
        return state
    }

    // For the removal of Haven. Gives the tools that can still have the extension after it.
    public func turnEachOff() async -> [Adapter] {
        var stayed: [Adapter] = []
        for adapter in all where hasACopy(of: adapter) {
            let state = await turnOff(adapter)
            if state == .on || state == .unknown {
                stayed.append(adapter)
            }
        }
        return stayed
    }

    // A tool without the extension has no copy.
    private func hasACopy(of adapter: Adapter) -> Bool {
        Self.isThere(copy(of: adapter))
    }

    // A new version of Haven can have a new version of an extension. A tool loads the copy in the
    // support folder, so that copy gets the new files. A tool that made a copy of its own has a
    // command for that, which runs only for a tool that uses the extension.
    public func bringCopiesUpToDate() async {
        for adapter in all {
            await changes.run(for: adapter.id) { await bringTheCopyUpToDate(of: adapter) }
        }
    }

    private func bringTheCopyUpToDate(of adapter: Adapter) async {
        guard hasACopy(of: adapter) else {
            return
        }
        do {
            let new = try ExtensionCopy(of: adapter, marks: marks)
            if adapter.definition.update != nil, !new.isIn(copy(of: adapter)) {
                try Data().write(to: markOfAnOldVersion(of: adapter))
            }
            try new.write(to: copy(of: adapter))
        } catch {
            Self.log.error("Haven cannot write the extension for \(adapter.id, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return
        }
        await giveTheNewVersion(to: adapter)
    }

    // The mark stays until the command worked. So a start at which the shell gives no answer is not the
    // only try.
    private func giveTheNewVersion(to adapter: Adapter) async {
        guard let update = adapter.definition.update, Self.isThere(markOfAnOldVersion(of: adapter)), await state(of: adapter) == .on else {
            return
        }
        let result = await shell.run(command(update, of: adapter), timeout: Self.changeTime)
        guard result.status == 0 else {
            Self.log.error("\(adapter.id, privacy: .public) did not take the new extension. \(result.statusText, privacy: .public) \(result.output, privacy: .private)")
            return
        }
        removeTheMark(of: adapter)
    }

    // An empty file next to the copy. It is there while the tool can have an older version of the extension
    // than the copy.
    private func markOfAnOldVersion(of adapter: Adapter) -> URL {
        copies.appending(path: ".\(adapter.id).old-version", directoryHint: .notDirectory)
    }

    private func removeTheMark(of adapter: Adapter) {
        try? FileManager.default.removeItem(at: markOfAnOldVersion(of: adapter))
    }

    private static func isThere(_ file: URL) -> Bool {
        FileManager.default.fileExists(atPath: file.path(percentEncoded: false))
    }

    func copy(of adapter: Adapter) -> URL {
        copies.appending(path: adapter.id, directoryHint: .isDirectory)
    }

    private func command(_ text: String, of adapter: Adapter) -> String {
        // The path has no slash at its end. A tool can compare it with the path that it stored.
        let folder = copies.appending(path: adapter.id, directoryHint: .notDirectory).path(percentEncoded: false)
        return text
            .replacingOccurrences(of: "{haven}", with: marks.haven)
            .replacingOccurrences(of: "{extension}", with: LoginShell.quoted(folder))
    }
}

// Runs the changes of one tool one after the other. For some tools, an update is a complete install. So an
// update that runs next to a removal could give the tool the extension again.
private actor ChangesInTurn {
    private var last: [String: Task<Void, Never>] = [:]

    func run<Answer: Sendable>(for tool: String, _ change: @escaping @Sendable () async -> Answer) async -> Answer {
        let earlier = last[tool]
        let task = Task {
            await earlier?.value
            return await change()
        }
        last[tool] = Task { _ = await task.value }
        return await task.value
    }
}

// What Haven writes in place of the marks in the files of an extension.
struct ExtensionMarks: Sendable {
    static let havenMark = "{{haven}}"
    // The place of this mark is between the quotes of a JSON text.
    static let toolMark = "{{tool}}"
    // This mark has no quotes around it in a shell script.
    static let toolInAShellMark = "{{tool in a shell}}"

    // The name of this Haven in the extension.
    let haven: String
    // The haven tool of this Haven. An AI tool starts it as the MCP server of Haven.
    let tool: URL

    func filled(in data: Data) throws -> Data {
        guard let text = String(data: data, encoding: .utf8) else {
            return data
        }
        let path = tool.path(percentEncoded: false)
        return Data(
            text
                .replacingOccurrences(of: Self.havenMark, with: haven)
                .replacingOccurrences(of: Self.toolMark, with: try insideAJSONText(path))
                .replacingOccurrences(of: Self.toolInAShellMark, with: LoginShell.quoted(path))
                .utf8
        )
    }

    private func insideAJSONText(_ text: String) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return String(decoding: try encoder.encode(text).dropFirst().dropLast(), as: UTF8.self)
    }
}

// The files of an extension with the values of this Haven in them.
struct ExtensionCopy {
    // The path of each file inside the extension, with its content.
    let files: [String: Data]

    init(of adapter: Adapter, marks: ExtensionMarks) throws {
        let template = try Self.files(in: adapter.template)
        guard !template.isEmpty else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        files = try template.mapValues { try marks.filled(in: $0) }
    }

    // Writes the files when the folder does not have exactly these. A tool can run a file of the
    // folder at any moment. So the folder changes only when it must, and then in one step. True
    // when the folder changed.
    @discardableResult
    func write(to folder: URL) throws -> Bool {
        guard !isIn(folder) else {
            return false
        }

        let manager = FileManager.default
        try manager.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        let new = folder.deletingLastPathComponent().appending(path: ".\(folder.lastPathComponent).new", directoryHint: .isDirectory)
        try? manager.removeItem(at: new)
        for (path, data) in files {
            let file = new.appending(path: path, directoryHint: .notDirectory)
            try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
        }

        guard manager.fileExists(atPath: folder.path(percentEncoded: false)) else {
            try manager.moveItem(at: new, to: folder)
            return true
        }
        _ = try manager.replaceItemAt(folder, withItemAt: new)
        return true
    }

    func isIn(_ folder: URL) -> Bool {
        (try? Self.files(in: folder)) == files
    }

    // Each file below the folder, with its path inside the folder. A tool can keep its files in a
    // hidden folder, so those count too.
    private static func files(in folder: URL) throws -> [String: Data] {
        let path = folder.standardizedFileURL.path(percentEncoded: false)
        let root = path.hasSuffix("/") ? path : "\(path)/"
        let keys: [URLResourceKey] = [.isRegularFileKey]
        guard let found = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else {
            throw CocoaError(.fileReadNoSuchFile)
        }

        var files: [String: Data] = [:]
        for case let file as URL in found {
            guard try file.resourceValues(forKeys: Set(keys)).isRegularFile == true, file.lastPathComponent != ".DS_Store" else {
                continue
            }
            let path = file.standardizedFileURL.path(percentEncoded: false)
            guard path.hasPrefix(root) else {
                continue
            }
            files[String(path.dropFirst(root.count))] = try Data(contentsOf: file)
        }
        return files
    }
}
