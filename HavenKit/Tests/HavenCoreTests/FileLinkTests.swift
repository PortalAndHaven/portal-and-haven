import Testing
@testable import HavenCore

struct FileLinkTests {
    @Test(arguments: [
        ("/Users/someone/shop/app/User.php", FileLink(path: "/Users/someone/shop/app/User.php")),
        ("~/notes.txt", FileLink(path: "~/notes.txt")),
        ("./x", FileLink(path: "./x")),
        ("app/Services/PaymentService.php", FileLink(path: "app/Services/PaymentService.php")),
        ("app/User.php:12", FileLink(path: "app/User.php", line: 12)),
        ("app/User.php:12:3", FileLink(path: "app/User.php", line: 12)),
        ("app/User.php:12-20", FileLink(path: "app/User.php", line: 12)),
        ("app/User.php:12:", FileLink(path: "app/User.php", line: 12)),
        ("src/x.ts(12,3)", FileLink(path: "src/x.ts", line: 12)),
        ("app/User.php#L12-L20", FileLink(path: "app/User.php", line: 12)),
        ("docs/plan (2).md", FileLink(path: "docs/plan (2).md")),
        ("docs/12:30 notes.md", FileLink(path: "docs/12:30 notes.md")),
    ])
    func aPathOfTheEngineIsAFile(text: String, link: FileLink) {
        #expect(FileLink(link: text) == link)
    }

    @Test(arguments: [
        ("file:///Users/someone/My%20notes.md", FileLink(path: "/Users/someone/My notes.md")),
        ("file://Mac-mini.local/Users/someone/User.php", FileLink(path: "/Users/someone/User.php")),
        ("FILE:///Users/someone/User.php", FileLink(path: "/Users/someone/User.php")),
        ("file:///Users/someone/User.php:12", FileLink(path: "/Users/someone/User.php", line: 12)),
        ("file:///Users/someone/User.php#L12", FileLink(path: "/Users/someone/User.php", line: 12)),
        ("file:///Users/someone/100%.txt", FileLink(path: "/Users/someone/100%.txt")),
        ("txmt://open?url=file:///Users/someone/My%2520notes.php&line=12", FileLink(path: "/Users/someone/My notes.php", line: 12)),
        ("txmt://open?url=file:///Users/someone/User.php&line=12", FileLink(path: "/Users/someone/User.php", line: 12)),
        ("txmt://open?url=file%3A%2F%2F%2FUsers%2Fsomeone%2FUser.php&line=7&column=3", FileLink(path: "/Users/someone/User.php", line: 7)),
        ("txmt://open/?url=file:///Users/someone/User.php", FileLink(path: "/Users/someone/User.php")),
        ("phpstorm://open?file=/Users/someone/User.php&line=12", FileLink(path: "/Users/someone/User.php", line: 12)),
        ("openphpstorm:///Users/someone/User.php:12", FileLink(path: "/Users/someone/User.php", line: 12)),
        ("vscode://file/Users/someone/User.php:12:3", FileLink(path: "/Users/someone/User.php", line: 12)),
    ])
    func aLinkOfAnEditorNamesAFile(text: String, link: FileLink) {
        #expect(FileLink(link: text) == link)
    }

    // In a session on this Mac, the editor opens its own link.
    @Test func aLinkOfAnEditorCanStayALink() {
        let file = FileLink(path: "/Users/someone/User.php")

        #expect(FileLink(link: "txmt://open?url=file:///Users/someone/User.php", takesLinksOfEditors: false) == nil)
        #expect(FileLink(link: "openphpstorm:///Users/someone/User.php", takesLinksOfEditors: false) == nil)
        #expect(FileLink(link: "file:///Users/someone/User.php", takesLinksOfEditors: false) == file)
        #expect(FileLink(link: "/Users/someone/User.php", takesLinksOfEditors: false) == file)
    }

    @Test func onlyAPathFromTheFolderOfTheSessionNeedsHaven() {
        #expect(FileLink(path: "/shop/a.txt").fullPath(home: "/Users/someone") == "/shop/a.txt")
        #expect(FileLink(path: "~/a.txt").fullPath(home: "/Users/someone") == "/Users/someone/a.txt")
        #expect(FileLink(path: "app/a.txt").fullPath(home: "/Users/someone") == nil)
        #expect(FileLink(path: "../a.txt").fullPath(home: "/Users/someone") == nil)
    }

    @Test(arguments: [
        "https://example.com/User.php",
        "HTTP://example.com",
        "mailto:someone@example.com",
        "tel:0123456789",
        "ssh://build.example.com",
        "shortcuts://run-shortcut?name=Anything",
        "txmt://open?line=12",
        "txmt://open?url=https://example.com/User.php",
        "file://",
        "",
        "/Users/someone/…/User.php",
    ])
    func eachOtherLinkIsNoFile(text: String) {
        #expect(FileLink(link: text) == nil)
    }
}
