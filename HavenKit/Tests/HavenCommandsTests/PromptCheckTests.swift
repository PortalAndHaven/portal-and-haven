import Testing
@testable import HavenCommands

// The forms of a command and of a file are those that the real AI tools took in a test on 2026-12-30.
struct PromptCheckTests {
    @Test(arguments: [
        ("/always-approve Fix it", "/always-approve"),
        ("  \n/review", "/review"),
        ("\u{200B}/review it", "/review"),
        ("!ls -la", "!ls"),
        (" \u{2060}!ls", "!ls"),
        ("!\u{301}ls", "!\u{301}ls"),
    ])
    func aTextCanStartWithACommand(text: String, command: String) {
        #expect(PromptCheck.command(in: text) == command)
    }

    @Test(arguments: ["Fix the tests", "Fix it, then run /review", "Is 1/2 right?", "Stop! Now", "", " \n "])
    func aTextWithNoCommandAtItsStart(text: String) {
        #expect(PromptCheck.command(in: text) == nil)
    }

    @Test func someToolsRunACommandInTheMiddleOfTheText() {
        #expect(PromptCheck.command(in: "Fix it and /goal all tests pass", anywhere: true) == "/goal")
        #expect(PromptCheck.command(in: "Look in /usr/bin and at 1 / 2", anywhere: true) == nil)
    }

    @Test(arguments: [
        ("See @~/notes.md", "@~/notes.md"),
        ("@/etc/hosts", "@/etc/hosts"),
        ("See @../other/notes.md now", "@../other/notes.md"),
        ("See @docs/../../notes.md", "@docs/../../notes.md"),
        ("See @\"~/my notes.md\" now", "@~/my notes.md"),
        ("See\n@\u{200B}~/notes.md", "@~/notes.md"),
        ("See @ ~/notes.md", "@~/notes.md"),
        ("one,@~/notes.md", "@~/notes.md"),
        ("@/Users/me/shop-old/notes.md", "@/Users/me/shop-old/notes.md"),
        ("@/Users/me/shop/../notes.md", "@/Users/me/shop/../notes.md"),
    ])
    func aTextCanAttachAFileFromOutsideTheProject(text: String, file: String) {
        #expect(PromptCheck.file(in: text, outside: "/Users/me/shop") == file)
    }

    @Test(arguments: [
        "See @docs/notes.md",
        "See @/Users/me/shop/docs/notes.md",
        "Mail me@/there or me@example.com",
        "Ask @someone about @types/node",
        "Use @MainActor @ 5 o'clock",
        "The file ~/notes.md",
        "@",
    ])
    func aTextWithNoFileFromOutsideTheProject(text: String) {
        #expect(PromptCheck.file(in: text, outside: "/Users/me/shop") == nil)
    }

    @Test func aLongPathIsCutInTheMessage() {
        #expect(PromptCheck.file(in: "@~/" + String(repeating: "a", count: 500), outside: nil)?.count == 61)
    }
}
