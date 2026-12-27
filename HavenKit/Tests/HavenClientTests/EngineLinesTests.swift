import Testing
@testable import HavenClient

struct EngineLinesTests {
    @Test func theLookOfAHavenStaysAndEachOtherSettingGoes() {
        let lines = EngineLines.ofTheLook([
            "font-family = Inconsolata",
            "palette = 0=#24292e",
            "background = #24292e",
            "cursor-style=bar",
            "input = path:/etc/hosts",
            "command = /bin/ls",
            "config-file = /tmp/other",
            "theme = /tmp/theme",
            "background-image = /tmp/picture.png",
            "background-opacity = 0.5",
            "clipboard-read = allow",
            "clipboard-write-limit-bytes = unlimited",
            "clipboard-paste-protection = false",
            "title-report = true",
            "keybind = super+v=text:x",
            "custom-shader = /tmp/shader.glsl",
        ])

        #expect(lines == ["font-family = Inconsolata", "palette = 0=#24292e", "background = #24292e", "cursor-style = bar"])
    }

    @Test(arguments: ["\n", "\r", "\r\n", "\u{2028}"])
    func aLineCannotBringASecondLine(separator: String) {
        #expect(EngineLines.ofTheLook(["font-size = 14\(separator)input = path:/etc/hosts"]).isEmpty)
        #expect(!EngineLines.file(look: ["font-size = 14\(separator)input = path:/etc/hosts"]).contains("input"))
    }

    @Test func aCommentAndALineWithoutAValueAreNoSettings() {
        #expect(EngineLines.ofTheLook(["# font-size = 14", "font-size", ""]).isEmpty)
    }

    @Test func theLinesOfPortalComeLast() {
        let lines = EngineLines.file(look: ["font-size = 14"]).split(separator: "\n").map(String.init)

        #expect(lines.first == "font-size = 14")
        #expect(Array(lines.dropFirst()) == EngineLines.ofPortal)
        #expect(lines.suffix(3) == ["clipboard-read = deny", "clipboard-write-limit-bytes = 0", "title-report = false"])
    }

    @Test func aFileThatPortalWroteStaysTheSameAfterASecondCheck() {
        let text = EngineLines.file(look: ["font-size = 14", "palette = 1=#ff0000"])

        #expect(EngineLines.file(look: text.split(separator: "\n").map(String.init)) == text)
    }
}
