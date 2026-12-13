import Foundation

// An adapter connects one AI tool to the command `haven report`. It is a folder with this
// definition in the file `adapter.json` and the extension of the tool in the folder `extension`.
// It is data: the code of Haven knows no AI tool.
//
// Haven runs each command in the login shell of the user. A command can have two marks:
// `{haven}` is the name of this Haven in the extension, and `{extension}` is the folder of the
// copy of the extension, with quotes for the shell.
public struct AdapterDefinition: Codable, Equatable, Sendable {
    // The id that the extension gives with each report, such as claude-code.
    public let id: String
    // The name of the tool for the user.
    public let name: String
    // The command that starts the tool. Haven shows the adapter when the shell knows it.
    public let program: String
    // Ends with no error when the tool has the extension and uses it.
    let check: String
    let install: String
    let remove: String
    // The command that opens an old conversation of the tool. The mark `{conversation}` is the
    // place of the id of the conversation. Nil for a tool that cannot open an old conversation.
    let continueCommand: String?

    static let conversationMark = "{conversation}"

    public init(id: String, name: String, program: String, check: String, install: String, remove: String, continueCommand: String? = nil) {
        self.id = id
        self.name = name
        self.program = program
        self.check = check
        self.install = install
        self.remove = remove
        self.continueCommand = continueCommand
    }

    // The shell command that opens a conversation again. Nil when the tool has no such command.
    // Nil also for an id that the tool can read as something else than an id. A program in a
    // session gives the id, and an id such as `--some-option` would change how the tool starts.
    public func continueCommand(forConversation id: String) -> String? {
        guard let continueCommand, let first = id.unicodeScalars.first, Self.lettersAndDigits.contains(first) else {
            return nil
        }
        guard id.unicodeScalars.allSatisfy({ Self.lettersAndDigits.contains($0) || "-_.".unicodeScalars.contains($0) }) else {
            return nil
        }
        return continueCommand.replacingOccurrences(of: Self.conversationMark, with: LoginShell.quoted(id))
    }

    private static let lettersAndDigits = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case program
        case check
        case install
        case remove
        case continueCommand = "continue"
    }

    static let fileName = "adapter.json"
    static let extensionFolderName = "extension"
    // The mark for the name of this Haven in a file of the extension.
    static let nameMarkInAFile = "{{haven}}"
}

// One adapter of the Haven app, with the place of its files.
public struct Adapter: Equatable, Sendable, Identifiable {
    public let definition: AdapterDefinition
    // The extension as the Haven app has it. Each file can have the mark for the name.
    let template: URL

    public var id: String { definition.id }
    public var name: String { definition.name }

    // The adapters of a folder, in the order of their names. A folder without a definition that
    // Haven can read is no adapter.
    public static func all(in folder: URL) -> [Adapter] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return folders
            .compactMap { adapter(in: $0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func adapter(in folder: URL) -> Adapter? {
        let file = folder.appending(path: AdapterDefinition.fileName, directoryHint: .notDirectory)
        guard let data = try? Data(contentsOf: file), let definition = try? JSONDecoder().decode(AdapterDefinition.self, from: data) else {
            return nil
        }
        // The id is the name of a folder of Haven.
        guard !definition.id.isEmpty, definition.id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else {
            return nil
        }
        return Adapter(
            definition: definition,
            template: folder.appending(path: AdapterDefinition.extensionFolderName, directoryHint: .isDirectory)
        )
    }
}
