import Foundation
import HavenClient
import HavenCore
import HavenLink

// The config file of the terminal engine: the lines of the Ghostty config that Haven sends, and
// the key bindings that Portal removes from the engine (`EngineKeys`).
enum EngineConfig {
    private static let textSizeKey = "font-size"
    private static let backgroundKey = "background"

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
        let all = lines + (colors?.engineLines ?? []) + EngineKeys.configLines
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

    // The text size that the config file gives to a terminal. Nil when the file has no line for it.
    static func textSize(inFileAt path: String?) -> Float? {
        values(of: textSizeKey, inFileAt: path).compactMap(Float.init).last
    }

    // The background color of a terminal, as a number such as 0x282C34. Nil when the file has no
    // line for it, or names the color with a word.
    static func background(inFileAt path: String?) -> UInt32? {
        values(of: backgroundKey, inFileAt: path)
            .map { $0.hasPrefix("#") ? String($0.dropFirst()) : $0 }
            .compactMap { $0.count == 6 ? UInt32($0, radix: 16) : nil }
            .last
    }

    // In Ghostty the last line of a key wins. The value can be in double quotes.
    private static func values(of key: String, inFileAt path: String?) -> [String] {
        guard let path, let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            return []
        }
        return text.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, parts[0] == key else {
                return nil
            }
            return parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
    }
}
