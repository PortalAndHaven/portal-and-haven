import Testing
@testable import HavenCore

struct PlainTextTests {
    @Test(arguments: [
        ("  Review of the shop  ", "Review of the shop"),
        ("one\ntwo\r\nthree\tfour", "one two three four"),
        ("\u{1B}]2;x\u{7}red\u{1B}[31m", "]2;xred[31m"),
        ("a\u{202E}b\u{2066}c", "abc"),
        ("a\u{2028}b", "a b"),
        ("\u{1B}\u{7}", ""),
        ("caf\u{E9} \u{1F468}\u{200D}\u{1F469}", "caf\u{E9} \u{1F468}\u{200D}\u{1F469}"),
    ])
    func aNameIsOneLineWithoutControlCharacters(given: String, name: String) {
        #expect(PlainText.name(given, longest: 64) == name)
    }

    @Test(arguments: [
        ("Dep\u{200B}loy\u{2060}", "Deploy"),
        ("De\u{AD}ploy\u{FEFF}\u{3164}", "Deploy"),
        ("Deploy\u{200D}\u{FE0F}", "Deploy"),
        ("Deploy\u{E0041}\u{E0042}", "Deploy"),
        ("\u{1F468}\u{200D}\u{2764}\u{FE0F}\u{200D}\u{1F468}", "\u{1F468}\u{200D}\u{2764}\u{FE0F}\u{200D}\u{1F468}"),
        ("\u{645}\u{6CC}\u{200C}\u{200C}\u{62E}", "\u{645}\u{6CC}\u{200C}\u{62E}"),
    ])
    func aNameHasNoCharacterThatNobodySees(given: String, name: String) {
        #expect(Array(PlainText.name(given, longest: 64).unicodeScalars) == Array(name.unicodeScalars))
    }

    @Test func aNameHasAMaximumLength() {
        #expect(PlainText.name(String(repeating: "a", count: 100), longest: 64) == String(repeating: "a", count: 64))
        #expect(PlainText.name(String(repeating: "a", count: 63) + " b", longest: 64) == String(repeating: "a", count: 63))
    }

    @Test func aCharacterWithManyMarksHasAMaximumLengthToo() {
        let name = PlainText.name("a" + String(repeating: "\u{301}", count: 10_000), longest: 64)

        #expect(name.count == 1)
        #expect(name.utf8.count <= 64 * 4)
    }

    @Test func aTextForATerminalKeepsItsLines() {
        #expect(PlainText.forATerminal("one\n\ttwo\u{1B}[2J\u{9B}31m\r") == "one\n\ttwo[2J31m")
        #expect(PlainText.forATerminal("one\ntwo") == "one\ntwo")
    }
}
