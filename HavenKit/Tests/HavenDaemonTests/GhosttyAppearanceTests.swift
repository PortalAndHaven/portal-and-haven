import Foundation
import Testing
@testable import HavenDaemon

struct GhosttyAppearanceTests {
    private let folder = URL(filePath: "/tmp/hv-look-\(UUID().uuidString)", directoryHint: .isDirectory)

    private var configFile: URL { folder.appending(path: "config.ghostty") }

    private var themes: URL { folder.appending(path: "themes", directoryHint: .isDirectory) }

    private func appearance(config: String, themeFiles: [String: String] = [:]) throws -> GhosttyAppearance {
        try FileManager.default.createDirectory(at: themes, withIntermediateDirectories: true)
        try config.write(to: configFile, atomically: true, encoding: .utf8)
        for (name, text) in themeFiles {
            try text.write(to: themes.appending(path: name), atomically: true, encoding: .utf8)
        }
        return GhosttyAppearance(configFiles: [configFile, folder.appending(path: "config")], themeFolders: [themes])
    }

    @Test func theLinesAboutTheLookAndTheKeyboardStayAndTheRestGoes() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let appearance = try appearance(config: """
            # Font
            font-family = Inconsolata
            font-size = 14
            cursor-style = bar
            background-opacity = 0.9
            window-padding-balance = true
            unfocused-split-opacity = 0.85
            keybind = super+t=new_tab
            macos-option-as-alt = left
            copy-on-select = clipboard
            scrollback-limit = 262144000
            split-inherit-working-directory = true
            """)

        let lines = appearance.lines()

        #expect(lines == [
            "font-family = Inconsolata",
            "font-size = 14",
            "cursor-style = bar",
            "window-padding-balance = true",
            "macos-option-as-alt = left",
            "copy-on-select = clipboard",
        ])
    }

    @Test func theLinesOfTheThemeComeFirstSoTheLinesOfTheUserWin() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let appearance = try appearance(
            config: "theme = GitHub Dark\nbackground = #000000\n",
            themeFiles: ["GitHub Dark": "palette = 0=#24292e\nbackground = #24292e\nforeground = #d1d5da\n"]
        )

        let lines = appearance.lines()

        #expect(lines == ["palette = 0=#24292e", "background = #24292e", "foreground = #d1d5da", "background = #000000"])
    }

    @Test func aPairOfThemesGivesTheDarkTheme() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let appearance = try appearance(
            config: "theme = light:Day,dark:Night\n",
            themeFiles: ["Day": "background = #ffffff\n", "Night": "background = #101010\n"]
        )

        #expect(appearance.lines() == ["background = #101010"])
    }

    @Test func aThemeNameInQuotesFindsItsFile() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let appearance = try appearance(
            config: "theme = \"GitHub Dark\"\n",
            themeFiles: ["GitHub Dark": "background = #24292e\n"]
        )

        #expect(appearance.lines() == ["background = #24292e"])
    }

    @Test func aThemeThatIsNotThereGivesNoLine() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let appearance = try appearance(config: "theme = Missing\nfont-size = 13\n")

        #expect(appearance.lines() == ["font-size = 13"])
    }

    @Test func withoutAConfigThereAreNoLines() {
        let appearance = GhosttyAppearance(configFiles: [configFile], themeFolders: [themes])

        #expect(appearance.lines().isEmpty)
    }
}
