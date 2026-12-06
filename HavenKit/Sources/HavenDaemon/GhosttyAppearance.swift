import Foundation

// The lines of the Ghostty config of the user that Portal gives to its engine: the font, the
// theme, the colors and the cursor. Also three settings that change how the keyboard and the mouse
// work in the terminal. Portal can run on a different device. So Haven sends the lines. The lines
// of a theme file take the place of the theme name.
//
// The window settings and the key bindings stay out. Portal sets its own key bindings.
struct GhosttyAppearance {
    private static let keptKeys = [
        "font-", "theme", "background", "foreground", "palette", "cursor-", "selection-",
        "bold-is-bright", "minimum-contrast", "adjust-", "faint-opacity", "alpha-blending",
        "window-padding-", "macos-option-as-alt", "copy-on-select", "mouse-hide-while-typing",
    ]
    // The window of Portal is not transparent.
    private static let droppedKeys: Set<String> = ["background-opacity", "background-blur", "background-blur-radius"]

    let configFiles: [URL]
    let themeFolders: [URL]

    // The places where Ghostty and Macterm look for the config and the themes.
    static func standard(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> GhosttyAppearance {
        let config = home.appending(path: ".config/ghostty", directoryHint: .isDirectory)
        let support = home.appending(path: "Library/Application Support/com.mitchellh.ghostty", directoryHint: .isDirectory)
        return GhosttyAppearance(
            configFiles: [config, support].flatMap { folder in
                ["config.ghostty", "config"].map { folder.appending(path: $0, directoryHint: .notDirectory) }
            },
            themeFolders: [
                config.appending(path: "themes", directoryHint: .isDirectory),
                support.appending(path: "themes", directoryHint: .isDirectory),
                URL(filePath: "/Applications/Ghostty.app/Contents/Resources/ghostty/themes", directoryHint: .isDirectory),
                URL(filePath: "/Applications/Macterm.app/Contents/Resources/ghostty/themes", directoryHint: .isDirectory),
            ]
        )
    }

    // The theme comes first. In Ghostty, a line of the user wins over a line of the theme.
    func lines() -> [String] {
        let settings = configFiles
            .compactMap { try? String(contentsOf: $0, encoding: .utf8) }
            .flatMap(Self.settings)

        let theme = settings.last { $0.key == "theme" }.flatMap { themeLines(for: $0.value) } ?? []
        let rest = settings.filter { $0.key != "theme" && Self.isKept($0.key) }.map(\.line)
        return theme + rest
    }

    // Ghostty also accepts the value in double quotes.
    private func themeLines(for value: String) -> [String]? {
        let unquoted = value.count >= 2 && value.hasPrefix("\"") && value.hasSuffix("\"") ? String(value.dropFirst().dropLast()) : value
        guard let file = themeFile(for: Self.darkTheme(in: unquoted)), let text = try? String(contentsOf: file, encoding: .utf8) else {
            return nil
        }
        return Self.settings(in: text).filter { $0.key != "theme" && Self.isKept($0.key) }.map(\.line)
    }

    private func themeFile(for name: String) -> URL? {
        if name.hasPrefix("/") {
            return URL(filePath: name, directoryHint: .notDirectory)
        }
        return themeFolders
            .map { $0.appending(path: name, directoryHint: .notDirectory) }
            .first { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }
    }

    // The terminal of Portal is dark in each design. So a pair of themes for light and dark gives
    // the dark theme.
    private static func darkTheme(in value: String) -> String {
        let parts = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let dark = parts.first { $0.hasPrefix("dark:") } ?? parts.first { $0.hasPrefix("light:") } ?? value
        guard let colon = dark.firstIndex(of: ":"), dark.hasPrefix("dark:") || dark.hasPrefix("light:") else {
            return dark
        }
        return String(dark[dark.index(after: colon)...])
    }

    private static func isKept(_ key: String) -> Bool {
        guard !droppedKeys.contains(key) else {
            return false
        }
        return keptKeys.contains { $0.hasSuffix("-") ? key.hasPrefix($0) : key == $0 }
    }

    private static func settings(in text: String) -> [(key: String, value: String, line: String)] {
        text.split(whereSeparator: \.isNewline).compactMap { rawLine in
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.hasPrefix("#"), let equals = line.firstIndex(of: "=") else {
                return nil
            }
            let key = line[..<equals].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            return (key, value, "\(key) = \(value)")
        }
    }
}
