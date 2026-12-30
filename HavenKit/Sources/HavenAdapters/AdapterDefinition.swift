import Foundation

// An adapter connects one AI tool to the command `haven report`. It is a folder with this
// definition in the file `adapter.json` and the extension of the tool in the folder `extension`.
// It is data: the code of Haven knows no AI tool.
//
// Haven runs each command in the login shell of the user. A command can have two marks:
// `{haven}` is the name of this Haven in the extension, and `{extension}` is the folder of the
// copy of the extension, with quotes for the shell.
public struct AdapterDefinition: Codable, Equatable, Sendable {
    // Where a tool runs a slash command of the prompt that it starts with.
    public enum SlashCommands: String, Codable, Sendable {
        // The tool takes that prompt as plain text.
        case nowhere
        // Only as the first word. Spaces before it do not stop it in each tool.
        case atTheStart = "at_the_start"
        // At each place in the text where a word can start.
        case everywhere
    }

    // The id that the extension gives with each report, such as claude-code.
    public let id: String
    // The name of the tool for the user.
    public let name: String
    // The command that starts the tool. Haven shows the adapter when the shell knows it.
    public let program: String
    // Ends with the status 0 when the tool has the extension and uses it, and with 1 when it does not.
    // Each other status is no answer, for example when the tool cannot list its extensions.
    let check: String
    let install: String
    let remove: String
    // The command that opens an old conversation of the tool. The mark `{conversation}` is the
    // place of the id of the conversation. Nil for a tool that cannot open an old conversation.
    let continueCommand: String?
    // Brings the extension that the tool has up to date, after a new version of Haven changed the
    // copy of the extension. Nil when nothing reads a different copy than the one of Haven.
    let update: String?
    // The command that starts the tool with a prompt. The mark `{prompt}` is the place of the
    // prompt, with no quotes around it. Haven can start a session with such a tool. Nil for a tool
    // that Haven starts in a different way.
    public let startWithAPrompt: String?
    // Each adapter with a prompt command has this. Without it, Haven protects the prompt at each place.
    let runsSlashCommands: SlashCommands?
    // The place of the tool in the lists of the apps. A tool without one comes last.
    let place: Int?

    static let conversationMark = "{conversation}"
    // The zero width space. Antigravity CLI removes it before it sends the text to the AI. OpenCode and Grok
    // Build send it.
    static let invisibleMark: Unicode.Scalar = "\u{200B}"

    public init(
        id: String,
        name: String,
        program: String,
        check: String,
        install: String,
        remove: String,
        continueCommand: String? = nil,
        update: String? = nil,
        startWithAPrompt: String? = nil,
        runsSlashCommands: SlashCommands? = nil,
        place: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.program = program
        self.check = check
        self.install = install
        self.remove = remove
        self.continueCommand = continueCommand
        self.update = update
        self.startWithAPrompt = startWithAPrompt
        self.runsSlashCommands = runsSlashCommands
        self.place = place
    }

    // The prompt with no slash command that the tool runs. The prompt can come from a ticket that somebody
    // else wrote. `/goal` lets Antigravity CLI work until a goal is done, and `/always-approve` turns off
    // each permission question of Grok Build. In OpenCode, a command of the repository can run the text
    // after it in a shell, with no question. With an invisible character directly before the slash, a
    // command is plain text. Haven adds that character only where a command can run: a path with it in the
    // middle of the text could confuse the AI.
    public func promptWithoutSlashCommands(_ prompt: String) -> String {
        guard runsSlashCommands != .nowhere else {
            return prompt
        }
        var result = String.UnicodeScalarView()
        var aCommandCanStart = true
        for scalar in prompt.unicodeScalars {
            if scalar == "/", aCommandCanStart {
                result.append(Self.invisibleMark)
            }
            result.append(scalar)
            let isBeforeAWord = Self.canStandBeforeAWord(scalar)
            aCommandCanStart = runsSlashCommandsAnywhere ? isBeforeAWord : aCommandCanStart && isBeforeAWord
        }
        return String(result)
    }

    // True also when the adapter does not tell it.
    public var runsSlashCommandsAnywhere: Bool {
        runsSlashCommands ?? .everywhere == .everywhere
    }

    private static func canStandBeforeAWord(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isWhitespace || [.control, .format].contains(scalar.properties.generalCategory)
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
        case update
        case startWithAPrompt = "prompt"
        case runsSlashCommands = "runs_slash_commands"
        case place
    }

    static let fileName = "adapter.json"
    static let extensionFolderName = "extension"
}

// One adapter of the Haven app, with the place of its files.
public struct Adapter: Equatable, Sendable, Identifiable {
    public let definition: AdapterDefinition
    // The extension as the Haven app has it. Each file can have the marks of `ExtensionMarks`.
    let template: URL

    public var id: String { definition.id }
    public var name: String { definition.name }

    // The adapters of a folder, in the order of their places and then of their names. A folder without a
    // definition that Haven can read is no adapter.
    public static func all(in folder: URL) -> [Adapter] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return folders
            .compactMap { adapter(in: $0) }
            .sorted { first, second in
                let places = (first.definition.place ?? .max, second.definition.place ?? .max)
                guard places.0 == places.1 else {
                    return places.0 < places.1
                }
                return first.name.localizedStandardCompare(second.name) == .orderedAscending
            }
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
