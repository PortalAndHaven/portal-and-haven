import Testing
@testable import HavenClient

struct ShellWordTests {
    @Test(arguments: [
        ("/Users/someone/.haven/files/abcdefgh/image-1a2b3c4d.png", "/Users/someone/.haven/files/abcdefgh/image-1a2b3c4d.png"),
        ("/tmp/My notes (2).txt", "/tmp/My\\ notes\\ \\(2\\).txt"),
        ("/tmp/$HOME `ls`; rm.txt", "/tmp/\\$HOME\\ \\`ls\\`\\;\\ rm.txt"),
        ("/tmp/it's \"here\".txt", "/tmp/it\\'s\\ \\\"here\\\".txt"),
        ("/tmp/a\\b.txt", "/tmp/a\\\\b.txt"),
        ("/tmp/café-日本.png", "/tmp/café-日本.png"),
    ])
    func eachCharacterThatAShellCanReadAsSomethingElseHasABackslash(path: String, word: String) {
        #expect(ShellWord.word(for: path) == word)
    }

    // A space with an accent after it is one character of Swift. The shell still sees the space.
    @Test func aSpaceWithAnAccentAfterItHasABackslashToo() {
        let word = ShellWord.word(for: "/tmp/a \u{301}b")

        #expect(Array(word.utf8) == Array("/tmp/a\\ \u{301}b".utf8))
    }

    @Test func pathsHaveOneSpaceBetweenThem() {
        #expect(ShellWord.words(for: ["/tmp/a b.png", "/tmp/c.png"]) == "/tmp/a\\ b.png /tmp/c.png")
        #expect(ShellWord.words(for: ["/tmp/c.png"]) == "/tmp/c.png")
    }
}
