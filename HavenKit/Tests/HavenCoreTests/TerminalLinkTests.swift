import Foundation
import Testing
@testable import HavenCore

struct TerminalLinkTests {
    @Test(arguments: [
        "https://example.com/page?x=1",
        "http://localhost:8080",
        "HTTPS://EXAMPLE.COM",
        "mailto:someone@example.com",
    ])
    func aWebLinkAndAMailLinkOpenWithoutAQuestion(text: String) throws {
        let url = try #require(URL(string: text))

        let link = TerminalLink(text, permittedSchemes: [])

        #expect(link == .open(url))
    }

    @Test func aLinkOfAnotherKindAsksFirst() throws {
        let text = "openphpstorm:///Users/someone/shop/app/Models/User.php:12"
        let url = try #require(URL(string: text))

        let link = TerminalLink(text, permittedSchemes: [])

        #expect(link == .ask(url, scheme: "openphpstorm"))
    }

    @Test func aKindThatTheUserPermittedOpensWithoutAQuestion() throws {
        let text = "OpenPhpStorm:///Users/someone/shop/app/Models/User.php:12"
        let url = try #require(URL(string: text))

        let link = TerminalLink(text, permittedSchemes: ["openphpstorm"])

        #expect(link == .open(url))
    }

    @Test func thePermissionForOneKindDoesNotApplyToAnotherKind() throws {
        let text = "shortcuts://run-shortcut?name=Anything"
        let url = try #require(URL(string: text))

        let link = TerminalLink(text, permittedSchemes: ["openphpstorm"])

        #expect(link == .ask(url, scheme: "shortcuts"))
    }

    @Test(arguments: [
        "file:///Users/someone/tool.command",
        "FILE:///Applications/Calculator.app",
    ])
    func aFileLinkNeverOpensAlsoWhenTheUserPermittedIt(text: String) {
        let link = TerminalLink(text, permittedSchemes: ["file"])

        #expect(link == nil)
    }

    @Test(arguments: ["", "   ", "no link", "/Users/someone/file.txt", "://missing"])
    func aTextWithoutAKindOfLinkIsNoLink(text: String) {
        let link = TerminalLink(text, permittedSchemes: [])

        #expect(link == nil)
    }

    @Test func theSpaceAroundALinkDoesNotCount() throws {
        let url = try #require(URL(string: "https://example.com"))

        let link = TerminalLink("  https://example.com\n", permittedSchemes: [])

        #expect(link == .open(url))
    }
}
