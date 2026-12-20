import Testing
@testable import HavenClient

struct ExtraKeysTests {
    @Test func theTabKeysOfATerminalAppShowTheNextAndThePreviousSession() {
        #expect(ExtraKeys.action(for: KeyWithModifiers("]", shift: true)) == .showSession(.next))
        #expect(ExtraKeys.action(for: KeyWithModifiers("[", shift: true)) == .showSession(.previous))
        #expect(ExtraKeys.action(for: KeyWithModifiers("\t", command: false, control: true)) == .showSession(.next))
        #expect(ExtraKeys.action(for: KeyWithModifiers("\t", command: false, shift: true, control: true)) == .showSession(.previous))
    }

    @Test func controlCommandFIsTheFullScreen() {
        #expect(ExtraKeys.action(for: KeyWithModifiers("f", control: true)) == .fullScreen)
    }

    @Test func theModifierKeysMustBeEqual() {
        #expect(ExtraKeys.action(for: KeyWithModifiers("]")) == nil)
        #expect(ExtraKeys.action(for: KeyWithModifiers("[", shift: true, option: true)) == nil)
        #expect(ExtraKeys.action(for: KeyWithModifiers("\t", command: false)) == nil)
        #expect(ExtraKeys.action(for: KeyWithModifiers("\t", control: true)) == nil)
        #expect(ExtraKeys.action(for: KeyWithModifiers("f")) == nil)
        #expect(ExtraKeys.action(for: KeyWithModifiers("f", shift: true, control: true)) == nil)
    }

    @Test(arguments: ["1", "9", "w", "t", "g", "\r"])
    func aKeyOfTheGhosttyAppHasNoAction(key: String) {
        #expect(ExtraKeys.action(for: KeyWithModifiers(key)) == nil)
    }
}
