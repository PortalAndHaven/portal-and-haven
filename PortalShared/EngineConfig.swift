import Foundation
import HavenClient
import HavenCore
import HavenLink

// The config file of the terminal engine: the look that Haven sends, and the lines of Portal itself
// (`EngineLines`).
enum EngineConfig {
    private static let textSizeKey = "font-size"
    private static let backgroundKey = "background"
    // For a terminal of a Haven that did not send its look yet.
    static let fileWithNoLook = write([], toFileNamed: "ghostty-no-look.conf")?.path
    // For the sessions that a different person shares. Their Haven sends no look, so they have the colors of
    // Portal Dark on the black of the drawing "Session · Mac · Shared with you".
    static let fileOfASharedSession = write(ColorsAndFont.portalDark.engineLines + ["background = #000000"], toFileNamed: "ghostty-shared.conf", isShared: true)?.path

    private static func file(named name: String) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: HavenVariant.current.portalName, directoryHint: .isDirectory)
            .appending(path: name, directoryHint: .notDirectory)
    }

    // The file of an earlier start. An older Portal wrote each line that it got, so each line gets the
    // check again. Nil when there is no file.
    static func existingFile(named name: String) -> String? {
        guard let lines = lines(inFileAt: file(named: name).path(percentEncoded: false)) else {
            return nil
        }
        guard let written = write(lines, toFileNamed: name) else {
            removeFile(named: name)
            return nil
        }
        return written.path
    }

    private static func lines(inFileAt path: String?) -> [String]? {
        guard let path, let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            return nil
        }
        return text.split(whereSeparator: \.isNewline).map(String.init)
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
        write(lines + (colors?.engineLines ?? []), toFileNamed: name)
    }

    private static func write(_ look: [String], toFileNamed name: String, isShared: Bool = false) -> Written? {
        let text = EngineLines.file(look: look, ofASharedSession: isShared)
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
    // of Portal and the lines of Portal itself.
    static func linesOfHaven(inFileAt path: String?) -> [String] {
        let added = Set(ColorsAndFont.allCases.flatMap(\.engineLines) + EngineLines.ofPortal)
        return (lines(inFileAt: path) ?? []).filter { !added.contains($0) }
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
