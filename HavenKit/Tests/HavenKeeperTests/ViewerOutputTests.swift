import HavenScreen
import Testing
@testable import HavenKeeper

struct ViewerOutputTests {
    private func pass(_ text: String) -> String {
        var output = ViewerOutput()
        return String(decoding: output.pass(Array(text.utf8)), as: UTF8.self)
    }

    @Test(arguments: [
        "plain text é 🙂\r\n",
        "\u{1B}[31mred\u{1B}[0m",
        "\u{1B}[?1049h\u{1B}[2J\u{1B}[H",
        "\u{1B}(B\u{1B}=\u{1B}7\u{1B}8",
        "\u{1B}]11;rgb:00/00/00\u{7}after",
        "\u{1B}]4;1;#ff0000\u{1B}\\after",
        "\u{1B}]104\u{7}after",
        "\u{1B}]112\u{1B}\\after",
        "a bell \u{7} in the text",
    ])
    func whatTheScreenShowsPasses(text: String) {
        #expect(pass(text) == text)
    }

    @Test(arguments: [
        "\u{1B}]0;private title\u{7}",
        "\u{1B}]2;private title\u{1B}\\",
        "\u{1B}]7;file://mac/Users/me/private\u{7}",
        "\u{1B}]52;c;c2VjcmV0\u{7}",
        "\u{1B}]9;private\u{7}",
        "\u{1B}]777;notify;private;text\u{1B}\\",
        "\u{1B}]133;C;cmdline_url=private\u{7}",
        "\u{1B}]1337;File=private\u{7}",
        "\u{1B}]7501;state=blocked:msg=cHJpdmF0ZQ==\u{1B}\\",
        "\u{1B}]lprivate\u{1B}\\",
        "\u{1B}]\u{7}",
        "\u{1B}Pprivate\u{7}private\u{1B}\\",
        "\u{1B}_Gf=100,t=f;cHJpdmF0ZQ==\u{1B}\\",
        "\u{1B}^private\u{1B}\\",
        "\u{1B}Xprivate\u{1B}\\",
        "\u{1B}]2;private\u{18}",
        "\u{1B}]\u{18}",
    ])
    func whatTheScreenDoesNotShowDoesNotPass(sequence: String) {
        #expect(pass("before\(sequence)after") == "beforeafter")
    }

    @Test func aLinkKeepsItsTextAndLosesItsAddress() {
        #expect(pass("\u{1B}]8;;file:///Users/me/private\u{1B}\\text\u{1B}]8;;\u{1B}\\") == "text")
    }

    @Test func aNewSequenceEndsTheOneBeforeIt() {
        #expect(pass("\u{1B}]2;private\u{1B}[31mred") == "\u{1B}[31mred")
        #expect(pass("\u{1B}]2;private\u{1B}]52;c;private\u{7}after") == "after")
    }

    @Test func theStartOfATextInsideAnotherSequenceDoesNotPass() {
        var output = ViewerOutput()

        let passed = output.pass([0x1B, UInt8(ascii: "["), 0x9D] + Array("2;private\u{7}after".utf8))

        #expect(passed == [0x1B, UInt8(ascii: "[")] + Array("after".utf8))
    }

    // The terminal of the person decides what a byte means. So this asks the engine itself.
    @Test(arguments: [
        [0x1B],
        [0x1B, UInt8(ascii: "[")],
        [0x1B, UInt8(ascii: "(")],
        [0x1B, UInt8(ascii: "P"), 0x1B],
        [0x1B, UInt8(ascii: "]"), 0x1B],
    ])
    func noByteInsideASequenceLetsATitlePass(start: [UInt8]) throws {
        for byte in UInt8.min...UInt8.max {
            for title in ["]2;private\u{7}", "2;private\u{7}", "\u{1B}]2;private\u{7}"] {
                var output = ViewerOutput()
                let screen = try ScreenCopy(columns: 80, rows: 24)

                screen.write(output.pass(start + [byte] + Array(title.utf8)))

                #expect((screen.title ?? "").isEmpty, "The byte \(byte) after \(start) lets \(title.debugDescription) pass.")
            }
        }
    }

    @Test func aControlByteAfterAnEscapeDoesNotEndTheSequence() {
        var output = ViewerOutput()

        let passed = output.pass([0x1B, 0x0A, 0x7F, 0xC3, UInt8(ascii: "[")] + Array("31mred".utf8))

        #expect(passed == [0x0A] + Array("\u{1B}[31mred".utf8))
    }

    @Test func textAfterAChangeOfTheCharactersPasses() {
        let text = "\u{1B}(0\u{1F61D}\u{1B}(B after"

        #expect(pass(text) == text)
    }

    @Test func eachSplitOfTheOutputGivesTheSame() {
        let bytes = Array("a\u{1B}]2;private\u{1B}\\b\u{1B}[1;31mc\u{1B}]11;#000000\u{7}d\u{1B}Pprivate\u{1B}\\e".utf8)
        let expected = Array("ab\u{1B}[1;31mc\u{1B}]11;#000000\u{7}de".utf8)

        for split in 0...bytes.count {
            var output = ViewerOutput()
            #expect(output.pass(bytes[..<split]) + output.pass(bytes[split...]) == expected)
        }
    }

    @Test func theRestOfAnUnknownSequenceDoesNotPass() {
        var output = ViewerOutput(startsInASequence: true)

        let passed = output.pass(Array("private\u{7}still private\u{1B}\\after".utf8))

        #expect(passed == Array("after".utf8))
    }

    @Test func aNewSequenceEndsAnUnknownOne() {
        var output = ViewerOutput(startsInASequence: true)

        let passed = output.pass(Array("private\u{7}\u{1B}[31mred".utf8))

        #expect(passed == Array("\u{1B}[31mred".utf8))
    }
}
