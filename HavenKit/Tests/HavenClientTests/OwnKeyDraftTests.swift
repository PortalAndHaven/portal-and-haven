import Testing
@testable import HavenClient

struct OwnKeyDraftTests {
    @Test func aNewDraftIsNoKeyYet() {
        let draft = OwnKeyDraft()

        #expect(draft.key == nil)
        #expect(draft.face == nil)
        #expect(draft.pressedName == nil)
        #expect(draft.characterThatCannotBeHeld == nil)
    }

    @Test func aHeldKeyAloneIsNoKey() {
        var draft = OwnKeyDraft()
        draft.held = [.control]

        #expect(draft.key == nil)
        #expect(draft.face == nil)
    }

    @Test func aPressedKeyIsEnough() {
        var draft = OwnKeyDraft()
        draft.held = [.control]
        draft.pressed = .character("a")

        #expect(draft.key?.combination == KeyCombination(held: [.control], pressed: .character("a")))
        #expect(draft.key?.shows == .combination)
        #expect(draft.face == .text("⌃A"))
        #expect(draft.pressedName == "A")
    }

    @Test func aKeyWithAWordNeedsTheWord() {
        var draft = OwnKeyDraft()
        draft.pressed = .named(.enter)
        draft.show = .word

        #expect(draft.key == nil)
        #expect(draft.face == nil)

        draft.word = " go "

        #expect(draft.key?.shows == .word("go"))
        #expect(draft.face == .text("go"))
    }

    @Test func aKeyWithAnIconStartsWithTheFirstIconOfTheGrid() {
        var draft = OwnKeyDraft()
        draft.pressed = .named(.home)
        draft.show = .icon

        #expect(draft.key?.shows == .icon(.arrowLeftToLine))
        #expect(KeyIcon.allCases.first == .arrowLeftToLine)
    }

    @Test func theWordStaysWhileTheUserLooksAtAnIcon() {
        var draft = OwnKeyDraft()
        draft.pressed = .character("c")
        draft.show = .word
        draft.word = "stop"
        draft.show = .icon
        draft.show = .word

        #expect(draft.key?.shows == .word("stop"))
    }

    @Test func aCharacterThatIsNotOnAnAmericanKeyboardWorksWithoutAHeldKey() {
        var draft = OwnKeyDraft()
        draft.pressed = .character("é")

        #expect(draft.key != nil)

        draft.held = [.alt]

        #expect(draft.key == nil)
        #expect(draft.characterThatCannotBeHeld == "é")
    }

    @Test(arguments: [OwnKey.Shows.combination, .word("stop"), .icon(.star)])
    func aKeyWithoutAChangeStaysTheSameKey(shows: OwnKey.Shows) {
        let key = OwnKey(combination: KeyCombination(held: [.alt, .shift], pressed: .named(.left)), shows: shows)

        #expect(OwnKeyDraft(key).key == key)
    }

    @Test func twoNewKeysAreTwoKeys() {
        var first = OwnKeyDraft()
        var second = OwnKeyDraft()
        first.pressed = .named(.enter)
        second.pressed = .named(.enter)

        #expect(first.key?.id != second.key?.id)
    }
}
