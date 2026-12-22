import Testing
@testable import HavenClient

struct InputSplitterTests {
    private func bytes(_ text: String) -> [UInt8] {
        Array(text.utf8)
    }

    private func events(_ text: String) -> [InputEvent] {
        var splitter = InputSplitter()
        return splitter.feed(bytes(text))
    }

    @Test(arguments: [
        "ls -la\r",
        "\u{1B}[A",
        "\u{1B}[1;5C",
        "\u{1B}OP",
        "\u{1B}[97;5u",
        "\u{1B}[13;2u",
        "\u{1B}[<0;10;5M",
        "\u{1B}[<0;10;5m",
        "\u{1B}f",
        "\u{1B}[3~",
        "\u{1B}[1;2R",
    ])
    func whatTheUserDoesIsInput(text: String) {
        #expect(events(text) == [.input(bytes(text))])
    }

    @Test(arguments: [
        "\u{1B}[?62;22c",
        "\u{1B}[>1;10;0c",
        "\u{1B}[?1u",
        "\u{1B}[?2026;2$y",
        "\u{1B}[4;1$y",
        "\u{1B}[24;80R",
        "\u{1B}[0n",
        "\u{1B}[8;30;100t",
        "\u{1B}[?997;1n",
        "\u{1B}P>|ghostty 1.3.2\u{1B}\\",
        "\u{1B}]11;rgb:1e1e/1e1e/2e2e\u{1B}\\",
        "\u{1B}]11;rgb:1e1e/1e1e/2e2e\u{07}",
        "\u{1B}_Gi=1;OK\u{1B}\\",
    ])
    func whatTheTerminalAnswersIsAReply(text: String) {
        #expect(events(text) == [.reply(bytes(text))])
    }

    @Test func aWindowThatGetsOrLosesFocusIsAFocusEvent() {
        #expect(events("\u{1B}[I") == [.focus(true)])
        #expect(events("\u{1B}[O") == [.focus(false)])
    }

    @Test(arguments: [
        "\u{1C}",
        "\u{1B}[92;5u",
        "\u{1B}[92;5:1u",
        "\u{1B}[92;5:2u",
        "\u{1B}[92;69u",
        "\u{1B}[92;133u",
        "\u{1B}[92:124;5u",
        "\u{1B}[27;5;92~",
    ])
    func controlBackslashIsTheDetachKeyOnlyForAClientThatTakesIt(text: String) {
        var splitterOfPortal = InputSplitter(takesTheDetachKey: false)

        #expect(events(text) == [.detach])
        #expect(splitterOfPortal.feed(bytes("a\(text)b")) == [.input(bytes("a\(text)b"))])
    }

    @Test(arguments: [
        "\u{1B}[92;5:3u",
        "\u{1B}[92;6u",
        "\u{1B}[92;1u",
        "\u{1B}[93;5u",
        "\u{1B}[27;5;93~",
    ])
    func anotherKeyIsNotTheDetachKey(text: String) {
        #expect(events(text) == [.input(bytes(text))])
    }

    @Test func theOrderStaysAndInputThatFollowsInputIsOneEvent() {
        let result = events("ab\u{1B}[Ac\u{1B}[?62;22cd\u{1B}[I\u{1C}e")

        #expect(result == [
            .input(bytes("ab\u{1B}[Ac")),
            .reply(bytes("\u{1B}[?62;22c")),
            .input(bytes("d")),
            .focus(true),
            .detach,
            .input(bytes("e")),
        ])
    }

    @Test func aPasteIsInputAlsoWhenItHoldsTheDetachKeyOrAnAnswer() {
        let paste = "\u{1B}[200~text \u{1C} and \u{1B}[?62;22c\u{1B}[201~"

        #expect(events(paste + "x") == [.input(bytes(paste + "x"))])
    }

    @Test func aPasteThatArrivesInPiecesStaysInput() {
        var splitter = InputSplitter()
        var result: [InputEvent] = []

        result += splitter.feed(bytes("\u{1B}[200~first \u{1C}"))
        result += splitter.feed(bytes(" second\u{1B}[20"))
        result += splitter.feed(bytes("1~\u{1C}"))

        let joined = result.compactMap { event -> [UInt8]? in
            if case .input(let bytes) = event { return bytes }
            return nil
        }.flatMap { $0 }
        #expect(joined == bytes("\u{1B}[200~first \u{1C} second\u{1B}[201~"))
        #expect(result.last == .detach)
        #expect(result.filter { $0 == .detach }.count == 1)
    }

    @Test func aSequenceThatArrivesInTwoPiecesIsOneEvent() {
        var splitter = InputSplitter()

        let first = splitter.feed(bytes("\u{1B}[?62"))
        let second = splitter.feed(bytes(";22c"))

        #expect(first == [])
        #expect(splitter.pendingWait == nil)
        #expect(second == [.reply(bytes("\u{1B}[?62;22c"))])
    }

    @Test func aSingleEscapeWaitsShortAndBecomesInput() {
        var splitter = InputSplitter()

        let first = splitter.feed([0x1B])

        #expect(first == [])
        #expect(splitter.pendingWait == 25)
        #expect(splitter.flush() == [.input([0x1B])])
        #expect(splitter.pendingWait == nil)
    }

    @Test func anUnfinishedSequenceWaitsLonger() {
        var splitter = InputSplitter()

        _ = splitter.feed(bytes("\u{1B}]11;rgb:1e1e"))

        #expect(splitter.pendingWait == 500)
    }

    @Test func theBytesNeverChange() {
        let stream = "a\u{1B}[A\u{1B}[?62;22c\u{1B}]11;x\u{07}\u{1B}[200~p\u{1B}[201~\u{1B}Zz"
        var splitter = InputSplitter()
        var joined: [UInt8] = []

        for byte in bytes(stream) {
            for event in splitter.feed([byte]) {
                switch event {
                case .input(let bytes), .reply(let bytes): joined += bytes
                case .focus, .detach: break
                }
            }
        }

        #expect(joined == bytes(stream))
    }
}
