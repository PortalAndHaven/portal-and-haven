import HavenLink

// The two themes of Portal, with the colors of the drawing "Terminal themes · Portal Dark and
// Portal Light". A theme changes only the colors. The font and each other line of the Ghostty
// config of the Haven stay.
extension ColorsAndFont {
    var name: String {
        switch self {
        case .fromHaven: "From Haven"
        case .portalDark: "Portal Dark"
        case .portalLight: "Portal Light"
        }
    }

    // The lines that go after the lines of Haven. In Ghostty a later line wins.
    var engineLines: [String] {
        guard let colors = ThemeColors(self) else {
            return []
        }
        return [
            "background = \(colors.background)",
            "foreground = \(colors.text)",
            "cursor-color = \(colors.cursor)",
            "selection-background = \(colors.selection)",
        ] + colors.palette.enumerated().map { "palette = \($0.offset)=\($0.element)" }
    }
}

private struct ThemeColors {
    let background: String
    let text: String
    let cursor: String
    // The engine has no selection color with transparency. So this is the color of the drawing
    // mixed with the background: 25 percent of #B48CFF on dark and 20 percent of #7A3CF0 on light.
    let selection: String
    // Black, red, green, yellow, blue, magenta, cyan and white, then the same eight bright.
    let palette: [String]

    init?(_ choice: ColorsAndFont) {
        switch choice {
        case .fromHaven:
            return nil
        case .portalDark:
            background = "#1C1B20"
            text = "#E6E6EA"
            cursor = "#B48CFF"
            selection = "#423758"
            palette = [
                "#2A2930", "#FF5A50", "#32D35E", "#FFA51F", "#7AA2FF", "#B48CFF", "#5ED3D3", "#D9D9DE",
                "#5A5866", "#FF7A72", "#5EE07F", "#FFBE5C", "#9DBBFF", "#C9ABFF", "#85E3E3", "#FFFFFF",
            ]
        case .portalLight:
            background = "#FFFFFF"
            text = "#1D1C22"
            cursor = "#7A3CF0"
            selection = "#E4D8FC"
            palette = [
                "#1D1C22", "#D7362D", "#1F9A45", "#B86E00", "#2F5FD0", "#7A3CF0", "#0F8A8A", "#6E6C78",
                "#8A8896", "#F0443A", "#30C25A", "#F59A0A", "#4A7BF0", "#9560F5", "#17A8A8", "#2E2D35",
            ]
        }
    }
}
