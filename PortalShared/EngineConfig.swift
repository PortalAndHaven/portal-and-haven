import Foundation
import HavenCore
import HavenLink

// The config file of the terminal engine: the lines of the Ghostty config that Haven sends, and
// the key bindings of Portal.
enum EngineConfig {
    // Ghostty binds these keys to actions of its own app, such as quit and new window. The engine
    // then takes the key, and the menu of Portal never gets it. The terminal view of Portal for
    // the Mac also gives each key of a menu item to the menu first, see `MenuKeys`. These lines
    // stay for the keys with no menu item.
    //
    // The comma is the character here, because Ghostty binds its settings to the character. The
    // name `comma` means the key at that place of the keyboard. That is a different binding for
    // the engine. So a line with that name removes nothing.
    private static let keysOfTheGhosttyApp = [
        "super+q", "super+w", "super+shift+w", "super+alt+w", "super+n", "super+shift+n", "super+t",
        "super+d", "super+shift+d", "super+,", "super+shift+,", "super+enter",
    ]
    // The keys of Portal for the next and the previous session. Ghostty binds them to a jump to
    // the next and the previous prompt.
    private static let keysOfPortal = ["super+arrow_down", "super+arrow_up"]

    private static let textSizeKey = "font-size"

    private static func file(named name: String) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: HavenVariant.current.portalName, directoryHint: .isDirectory)
            .appending(path: name, directoryHint: .notDirectory)
    }

    static func existingFile(named name: String) -> String? {
        let path = file(named: name).path(percentEncoded: false)
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }

    static func removeFile(named name: String) {
        try? FileManager.default.removeItem(at: file(named: name))
    }

    struct Written {
        let path: String
        // False when the file already had the same content.
        let isChanged: Bool
    }

    // Nil when the file cannot be written. The colors of a theme of Portal come after the lines of
    // Haven, so they win.
    static func write(lines: [String], colors: ColorsAndFont?, toFileNamed name: String) -> Written? {
        let all = lines + (colors?.engineLines ?? []) + (keysOfTheGhosttyApp + keysOfPortal).map { "keybind = \($0)=unbind" }
        let text = all.joined(separator: "\n") + "\n"
        let file = file(named: name)
        let path = file.path(percentEncoded: false)
        guard (try? String(contentsOf: file, encoding: .utf8)) != text else {
            return Written(path: path, isChanged: false)
        }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
        } catch {
            return nil
        }
        return Written(path: path, isChanged: true)
    }

    #if DEBUG
    // The lines of Haven in a file that this enum wrote: each line before the colors of a theme
    // of Portal and the key bindings.
    static func linesOfHaven(inFileAt path: String?) -> [String] {
        guard let path, let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            return []
        }
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        let added = Set(ColorsAndFont.allCases.flatMap(\.engineLines))
        return lines.filter { !$0.hasPrefix("keybind = ") && !added.contains($0) }
    }
    #endif

    // The text size that the config file gives to a terminal. Nil when the file has no line for
    // it. In Ghostty the last line of a key wins. The value can be in double quotes.
    static func textSize(inFileAt path: String?) -> Float? {
        guard let path, let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            return nil
        }
        return text
            .split(whereSeparator: \.isNewline)
            .compactMap { line -> Float? in
                let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count == 2, parts[0] == textSizeKey else {
                    return nil
                }
                return Float(parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"")))
            }
            .last
    }
}
