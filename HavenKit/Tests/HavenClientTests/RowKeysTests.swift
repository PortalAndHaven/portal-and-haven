import Foundation
import Testing
@testable import HavenClient

private func combination(_ held: Set<HeldKey>, _ typed: String) throws -> KeyCombination {
    KeyCombination(held: held, pressed: try #require(PressedKey(typed: typed)))
}

struct ReadyKeyTests {
    @Test func theNewKeyComesAfterAltInMoreKeys() {
        let more = RowKeys().more.map(\.name)

        #expect(more == ["Alt", "Shift and Enter", "Pipe", "Tilde", "Slash", "Hyphen", "Reset text size", "Add image"])
        #expect(ReadyKey.shiftEnter.label == "⇧⏎")
    }

    // The released Portal stores these texts.
    @Test func theStoredNamesStayTheSame() {
        #expect(ReadyKey.allCases.map(\.rawValue) == [
            "escape", "tab", "control", "left", "up", "down", "right", "shift_tab", "alt", "shift_enter",
            "pipe", "tilde", "slash", "hyphen", "text_size", "add_image",
        ])
    }
}

struct PressedKeyTests {
    @Test(arguments: [
        ("a", PressedKey.character("a")),
        ("A", .character("A")),
        ("$", .character("$")),
        ("é", .character("é")),
        ("ab", .character("b")),
        ("a\n", .character("a")),
        (" ", .named(.space)),
        ("\u{2019}", .character("'")),
        ("\u{201C}", .character("\"")),
    ])
    func theLastCharacterOfTheFieldIsTheKey(typed: String, key: PressedKey) {
        #expect(PressedKey(typed: typed) == key)
    }

    @Test(arguments: ["", "\n", "\t", "\u{1B}", "\u{7F}"])
    func aTextWithoutAVisibleCharacterGivesNoKey(typed: String) {
        #expect(PressedKey(typed: typed) == nil)
    }

    @Test func theListOfTheOtherKeysHasTheOrderOfTheDrawing() {
        #expect(NamedKey.allCases.map(\.name) == [
            "Enter", "Tab", "Escape", "Space", "Backspace", "Delete", "Left arrow", "Up arrow", "Down arrow", "Right arrow",
            "Home", "End", "Page up", "Page down", "F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11", "F12",
        ])
    }
}

struct KeyCombinationTests {
    @Test(arguments: [
        (KeyCombination(held: [.control], pressed: .character("a")), "⌃A", "Control and A"),
        (KeyCombination(held: [.control], pressed: .character("A")), "⌃A", "Control and A"),
        (KeyCombination(held: [.shift], pressed: .named(.enter)), "⇧⏎", "Shift and Enter"),
        (KeyCombination(held: [.shift, .control], pressed: .named(.left)), "⌃⇧←", "Control, Shift and Left arrow"),
        (KeyCombination(held: [.shift, .alt, .control], pressed: .named(.pageDown)), "⌃⌥⇧pgdn", "Control, Alt, Shift and Page down"),
        (KeyCombination(held: [.alt], pressed: .character(".")), "⌥.", "Alt and ."),
        (KeyCombination(pressed: .named(.f12)), "F12", "F12"),
        (KeyCombination(pressed: .character("a")), "a", "a"),
        (KeyCombination(pressed: .character("A")), "A", "A"),
        (KeyCombination(pressed: .character("$")), "$", "$"),
    ])
    func theLabelAndTheNameSayWhatTheKeyDoes(combination: KeyCombination, label: String, name: String) {
        #expect(combination.label == label)
        #expect(combination.name == name)
    }

    @Test func aCharacterWithoutAHeldKeyIsAText() throws {
        #expect(try combination([], "a").action == .text("a"))
        #expect(try combination([], "A").action == .text("A"))
        #expect(try combination([], "$").action == .text("$"))
        #expect(try combination([], "é").action == .text("é"))
    }

    // The keyboard of iOS can give an upper case letter for "Press". The user did not ask for shift.
    @Test func aLetterWithAHeldKeyIsAKeyWithoutAShiftOfItsOwn() throws {
        #expect(try combination([.control], "A").action == .character("a", held: [.control]))
        #expect(try combination([.control, .shift], "a").action == .character("a", held: [.control, .shift]))
        #expect(try combination([.shift], "a").action == .character("a", held: [.shift]))
        #expect(try combination([.control], "$").action == .character("$", held: [.control]))
    }

    @Test func aNamedKeyIsAlwaysAKey() {
        #expect(KeyCombination(pressed: .named(.space)).action == .key(.space, held: []))
        #expect(KeyCombination(held: [.shift], pressed: .named(.enter)).action == .key(.enter, held: [.shift]))
    }

    @Test func aCharacterThatIsNotOnAnAmericanKeyboardWorksOnlyAlone() throws {
        #expect(try combination([], "€").isPossible)
        #expect(try !combination([.control], "€").isPossible)
        #expect(try !combination([.shift], "é").isPossible)
        #expect(try combination([.control, .alt, .shift], "~").isPossible)
        #expect(KeyCombination(held: [.control, .alt, .shift], pressed: .named(.f1)).isPossible)
    }

    @Test func onlyTheArrowsBackspaceAndDeleteRepeat() {
        let repeating = NamedKey.allCases.filter { KeyCombination(held: [.alt], pressed: .named($0)).repeats }

        #expect(repeating == [.backspace, .delete, .left, .up, .down, .right])
        #expect(!KeyCombination(pressed: .character("a")).repeats)
        #expect(ReadyKey.allCases.filter(\.repeats) == [.left, .up, .down, .right])
    }
}

struct KeyWordTests {
    @Test(arguments: [
        ("stop", "stop"),
        ("  go on ", "go on"),
        ("interrupt", "interr"),
        ("👍", "👍"),
    ])
    func aWordHasOneToSixCharacters(typed: String, word: String) {
        #expect(KeyWord.word(from: typed) == word)
    }

    @Test(arguments: ["", "   ", "\n"])
    func aTextWithoutAVisibleCharacterIsNoWord(typed: String) {
        #expect(KeyWord.word(from: typed) == nil)
    }

    @Test func theFieldKeepsSixCharacters() {
        #expect(KeyWord.shortened("interrupt") == "interr")
        #expect(KeyWord.shortened("go on ") == "go on ")
        #expect(KeyWord.shortened("a\nb") == "ab")
    }
}

struct RowKeysTests {
    private let lineStart = OwnKey(combination: KeyCombination(held: [.control], pressed: .character("a")), shows: .icon(.arrowLeftToLine))
    private let stop = OwnKey(combination: KeyCombination(held: [.control], pressed: .character("c")), shows: .word("stop"))
    private let wordLeft = OwnKey(combination: KeyCombination(held: [.alt, .shift], pressed: .named(.left)))

    private func afterARestart(_ keys: RowKeys) -> RowKeys {
        RowKeys(storedRow: keys.storedRow, storedOwnKeys: keys.storedOwnKeys)
    }

    @Test func aNewInstallHasTheStandardKeys() {
        #expect(RowKeys().inTheRow == ReadyKey.standard.map(RowKey.ready))
        #expect(RowKeys().storedOwnKeys.isEmpty)
    }

    @Test func aNewInstallOnTheIPadHasTheKeysOfTheIPad() {
        let keys = RowKeys(standard: ReadyKey.standardOnTheIPad)

        #expect(keys.inTheRow == ReadyKey.standardOnTheIPad.map(RowKey.ready))
        #expect(keys.more.contains(.ready(.tab)))
        #expect(Set(ReadyKey.standardOnTheIPad).count == ReadyKey.standardOnTheIPad.count)
    }

    @Test func theRowOfTheUserStaysOnTheIPad() {
        var keys = RowKeys(standard: ReadyKey.standardOnTheIPad)
        keys.remove(.ready(.pipe))
        keys.save(stop)
        let again = RowKeys(storedRow: keys.storedRow, storedOwnKeys: keys.storedOwnKeys, standard: ReadyKey.standardOnTheIPad)

        #expect(again == keys)
        #expect(!again.inTheRow.contains(.ready(.pipe)))
        #expect(again.inTheRow.last == .own(stop))
    }

    @Test func aDamagedRowOnTheIPadGivesTheKeysOfTheIPad() {
        let keys = RowKeys(storedRow: ["no such key"], standard: ReadyKey.standardOnTheIPad)

        #expect(keys.inTheRow == ReadyKey.standardOnTheIPad.map(RowKey.ready))
    }

    @Test func aNewKeyComesAtTheEndOfTheRow() {
        var keys = RowKeys()
        keys.save(stop)

        #expect(keys.inTheRow.last == .own(stop))
        #expect(keys.inTheRow.count == ReadyKey.standard.count + 1)
    }

    @Test func eachFaceIsThereAfterARestart() {
        var keys = RowKeys()
        [lineStart, stop, wordLeft].forEach { keys.save($0) }

        #expect(afterARestart(keys) == keys)
        #expect(afterARestart(keys).inTheRow.suffix(3) == [.own(lineStart), .own(stop), .own(wordLeft)])
        #expect(lineStart.face == .icon(.arrowLeftToLine))
        #expect(stop.face == .text("stop"))
        #expect(wordLeft.face == .text("⌥⇧←"))
    }

    @Test func aKeyThatLeavesTheRowIsInMoreKeysAndCanComeBack() {
        var keys = RowKeys()
        keys.save(stop)
        keys.remove(.own(stop))

        #expect(!keys.inTheRow.contains(.own(stop)))
        #expect(keys.more.last == .own(stop))
        #expect(afterARestart(keys).more.last == .own(stop))

        keys.add(.own(stop))
        keys.add(.own(stop))

        #expect(keys.inTheRow.filter { $0 == .own(stop) }.count == 1)
        #expect(!keys.more.contains(.own(stop)))
    }

    @Test func aChangedKeyKeepsItsPlace() {
        var keys = RowKeys()
        keys.save(stop)
        keys.save(lineStart)
        var changed = stop
        changed.shows = .combination
        keys.save(changed)

        #expect(keys.inTheRow.suffix(2) == [.own(changed), .own(lineStart)])

        keys.remove(.own(changed))
        keys.save(stop)

        #expect(!keys.inTheRow.contains(.own(stop)))
        #expect(keys.more.last == .own(stop))
    }

    @Test func onlyDeleteTakesAKeyAway() {
        var keys = RowKeys()
        keys.save(stop)
        keys.delete(stop)

        #expect(keys == RowKeys())

        // A key that is deleted cannot come back with an old order of the row.
        keys.inTheRow = [.own(stop), .ready(.tab)]

        #expect(keys.inTheRow == [.ready(.tab)])
    }

    @Test func theRowTakesANewOrder() {
        var keys = RowKeys(storedRow: ["escape", "tab"])
        keys.save(stop)
        keys.inTheRow = [.own(stop), .ready(.tab), .ready(.escape)]

        #expect(keys.storedRow == ["own:\(stop.id.uuidString)", "tab", "escape"])
    }

    // The released Portal reads the list of the row with `stringArray` and knows only its own names.
    @Test func anOlderPortalReadsTheListOfTheRow() {
        var keys = RowKeys()
        keys.save(stop)
        keys.add(.ready(.shiftEnter))

        #expect(keys.storedRow.contains("shift_enter"))
        #expect(keys.storedRow.prefix(8) == ["escape", "tab", "control", "left", "up", "down", "right", "shift_tab"])
        #expect(ReadyKey(rawValue: keys.storedRow[8]) == nil)
    }

    // An older Portal stores the list without the keys that it does not know.
    @Test func aKeyThatAnOlderPortalTookOutOfTheRowIsInMoreKeys() {
        var keys = RowKeys()
        keys.save(stop)
        let later = RowKeys(storedRow: ["tab", "escape"], storedOwnKeys: keys.storedOwnKeys)

        #expect(later.inTheRow == [.ready(.tab), .ready(.escape)])
        #expect(later.more.last == .own(stop))
    }

    @Test func aRowThatTheUserEmptiedStaysEmpty() {
        #expect(RowKeys(storedRow: [String]()).inTheRow.isEmpty)
    }

    @Test(arguments: [
        "escape" as any Sendable,
        12,
        ["nothing", "that", "is", "known"],
        [1, 2, 3],
        ["own:00000000-0000-0000-0000-000000000000"],
        ["row": "escape"],
    ])
    func aDamagedRowGivesTheStandardKeys(stored: any Sendable) {
        #expect(RowKeys(storedRow: stored).inTheRow == ReadyKey.standard.map(RowKey.ready))
    }

    @Test func aDamagedPartOfTheRowTakesNoOtherKeyWithIt() {
        let keys = RowKeys(storedRow: ["tab", 7, "nothing", "tab", "escape"] as [Any])

        #expect(keys.inTheRow == [.ready(.tab), .ready(.escape)])
    }

    @Test(arguments: [
        "",
        "no JSON",
        "{}",
        #"{"held":["control"],"character":"a"}"#,
        #"{"id":"00000000-0000-0000-0000-000000000001","held":["hyper"],"character":"a"}"#,
        #"{"id":"00000000-0000-0000-0000-000000000001","held":[],"character":"ab"}"#,
        #"{"id":"00000000-0000-0000-0000-000000000001","held":[],"character":""}"#,
        #"{"id":"00000000-0000-0000-0000-000000000001","held":[],"character":"\n"}"#,
        #"{"id":"00000000-0000-0000-0000-000000000001","held":[],"key":"f99"}"#,
        #"{"id":"00000000-0000-0000-0000-000000000001","held":[]}"#,
        #"{"id":"00000000-0000-0000-0000-000000000001","held":["control"],"character":"é"}"#,
    ])
    func aDamagedOwnKeyTakesNoOtherKeyWithIt(damaged: String) {
        var keys = RowKeys()
        keys.save(stop)
        let read = RowKeys(
            storedRow: ["escape", "own:00000000-0000-0000-0000-000000000001"] + keys.storedRow.suffix(1),
            storedOwnKeys: [damaged] + keys.storedOwnKeys
        )

        #expect(read.inTheRow == [.ready(.escape), .own(stop)])
        #expect(read.more.allSatisfy { $0.ownKey == nil })
    }

    @Test func damagedOwnKeysLeaveTheReadyKeysInTheRow() {
        for stored in ["text", 5, ["a": 1]] as [any Sendable] {
            #expect(RowKeys(storedRow: ["escape"], storedOwnKeys: stored).inTheRow == [.ready(.escape)])
        }
    }

    // An icon of a newer Portal. The key still does what the user chose.
    @Test func aKeyWithAnUnknownIconShowsItsCombination() throws {
        let key = try #require(OwnKey(stored: #"{"id":"00000000-0000-0000-0000-000000000001","held":["control"],"character":"a","icon":"rocket"}"#))

        #expect(key.face == .text("⌃A"))
    }

    @Test func twoOwnKeysWithOneIDAreOneKey() {
        let keys = RowKeys(storedRow: ["escape"], storedOwnKeys: [stop.stored, stop.stored])

        #expect(keys.more.filter { $0.ownKey != nil } == [.own(stop)])
    }

    @Test func voiceOverSaysTheWordOfTheKey() {
        #expect(RowKey.own(stop).spokenName == "stop, Control and C")
        #expect(RowKey.own(lineStart).spokenName == "Control and A")
        #expect(RowKey.ready(.shiftEnter).spokenName == "Shift and Enter")
    }

    @Test func theIconsAreTheIconsOfTheGrid() {
        #expect(KeyIcon.allCases.count == 24)
        #expect(Set(KeyIcon.allCases.map(\.name)).count == 24)
    }
}
