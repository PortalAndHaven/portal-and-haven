import Foundation
import Testing
@testable import HavenCore

struct KeyPressTests {
    @Test(arguments: [
        ("enter", "enter"),
        ("Return", "enter"),
        ("esc", "escape"),
        ("shift+tab", "shift+tab"),
        ("Ctrl+C", "ctrl+c"),
        ("ctrl+c", "ctrl+c"),
        ("ctrl+shift+c", "ctrl+shift+C"),
        ("Option+B", "option+b"),
        ("shift+g", "shift+G"),
        ("É", "shift+É"),
        ("ß", "ß"),
        ("alt+control+left", "ctrl+option+left"),
        ("PageDown", "page-down"),
        ("1", "1"),
        ("y", "y"),
        ("Y", "shift+Y"),
        ("+", "+"),
        ("ctrl++", "ctrl++"),
        ("é", "é"),
    ])
    func aKeyHasOneText(text: String, expected: String) throws {
        let press = try #require(KeyPress(text))

        #expect(press.text == expected)
        #expect(KeyPress(press.text) == press)
    }

    @Test(arguments: ["", " ", "yes", "ctrl+", "ctrl+ctrl+c", "hyper+a", "\u{1B}", "\n"])
    func aTextThatIsNoKeyGivesNil(text: String) {
        #expect(KeyPress(text) == nil)
    }

    @Test func aKeyIsItsTextInAMessage() throws {
        let keys = try [#require(KeyPress("shift+tab")), KeyPress(.enter)]

        let data = try JSONEncoder().encode(keys)

        #expect(String(decoding: data, as: UTF8.self) == #"["shift+tab","enter"]"#)
        #expect(try JSONDecoder().decode([KeyPress].self, from: data) == keys)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode([KeyPress].self, from: Data(#"["what"]"#.utf8)) }
    }
}
