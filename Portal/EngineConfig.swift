import Foundation
import HavenCore

// The config file of the terminal engine: the lines of the Ghostty config that Haven sends, and
// the key bindings of Portal.
enum EngineConfig {
    // Ghostty binds these keys to actions of its own app, such as quit and new window. The engine
    // then takes the key, and the menu of Portal never gets it.
    private static let keysOfTheGhosttyApp = [
        "super+q", "super+w", "super+shift+w", "super+alt+w", "super+n", "super+shift+n", "super+t",
        "super+d", "super+shift+d", "super+comma", "super+shift+comma", "super+enter",
    ]

    private static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: HavenVariant.current.portalName, directoryHint: .isDirectory)
            .appending(path: "ghostty.conf", directoryHint: .notDirectory)
    }

    static func existingFile() -> String? {
        let path = file.path(percentEncoded: false)
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }

    // Nil when the file cannot be written.
    static func write(lines: [String]) -> String? {
        let all = lines + keysOfTheGhosttyApp.map { "keybind = \($0)=unbind" }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try (all.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
        } catch {
            return nil
        }
        return file.path(percentEncoded: false)
    }
}
