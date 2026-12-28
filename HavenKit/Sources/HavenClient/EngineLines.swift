import Foundation

// The lines of the config file of the terminal engine.
//
// Haven reads the look of the terminal from the Ghostty config of the user and sends it to each
// Portal. Portal does not trust that the other side sends only the look. So both sides use the same
// rule here: Haven for what it sends, and Portal for what it gives to its engine.
public enum EngineLines {
    private static let keptKeys = [
        "font-", "background", "foreground", "palette", "cursor-", "selection-",
        "bold-is-bright", "minimum-contrast", "adjust-", "faint-opacity", "alpha-blending",
        "window-padding-", "macos-option-as-alt", "copy-on-select", "mouse-hide-while-typing",
    ]

    // What Portal decides for each terminal: the keys that the engine leaves to Portal and what a
    // program in a session can do with the clipboard and the title. A program can still copy a text
    // (OSC 52). The other way to write the clipboard (OSC 5522) also takes files, and Portal has no
    // question for it.
    public static let ofPortal = EngineKeys.configLines + [
        "clipboard-read = deny",
        "clipboard-write-limit-bytes = 0",
        "title-report = false",
    ]

    // For the session of a different person, who shares it. This user only looks at it: no text is a link,
    // a selection copies nothing, and the mouse is never for the program, so a scroll always moves the text.
    //
    // This user does not know the programs of that session. So they cannot write to the clipboard, and there
    // are no images. An image can name a file of this Mac or fill the memory. Haven removes this too, but a
    // changed Haven does not.
    static let ofASharedSession = [
        "clipboard-write = deny", "copy-on-select = false", "link-osc8 = false", "link-url = false",
        "image-storage-limit = 0", "mouse-reporting = false",
    ] + EngineKeys.linesOfASharedSession

    // One setting of a config text. Nil for a comment and for a line that is no setting.
    public struct Setting: Equatable, Sendable {
        public let key: String
        public let value: String

        public init?(_ line: some StringProtocol) {
            let line = line.trimmingCharacters(in: .whitespaces)
            guard !line.hasPrefix("#"), !line.contains(where: \.isNewline), let equals = line.firstIndex(of: "=") else {
                return nil
            }
            key = line[..<equals].trimmingCharacters(in: .whitespaces)
            value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        }

        public var line: String {
            "\(key) = \(value)"
        }

        // True for the font, the colors, the cursor and some settings of the keyboard and the mouse.
        public var isOfTheLook: Bool {
            EngineLines.keptKeys.contains { $0.hasSuffix("-") ? key.hasPrefix($0) : key == $0 }
        }
    }

    // The lines that Portal takes from a Haven or from an older file.
    public static func ofTheLook(_ lines: [String]) -> [String] {
        lines.compactMap(Setting.init).filter(\.isOfTheLook).map(\.line)
    }

    // The complete text of the file. In Ghostty the last line of a key wins, so the lines of Portal
    // come last.
    public static func file(look lines: [String], ofASharedSession isShared: Bool = false) -> String {
        (ofTheLook(lines) + ofPortal + (isShared ? ofASharedSession : [])).joined(separator: "\n") + "\n"
    }
}
