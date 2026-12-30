import Foundation
import Testing
@testable import HavenClient

struct PageFileTests {
    @Test(arguments: [
        ("portal-page://page/css/style.css", "css/style.css", "text/css; charset=utf-8"),
        ("portal-page://page/chart.PNG", "chart.PNG", "image/png"),
        ("portal-page://page/with%20space%20%C3%A9.svg", "with space é.svg", "image/svg+xml"),
        ("portal-page://page/app.mjs?v=2#top", "app.mjs", "text/javascript; charset=utf-8"),
        ("portal-page://page/a/b/../c/font.woff2", "a/c/font.woff2", "font/woff2"),
        ("portal-page://page/%252e%252e/a.png", "%2e%2e/a.png", "image/png"),
    ])
    func anAddressOfTheFolderGivesItsFile(address: String, place: String, mimeType: String) throws {
        // WebKit takes the steps out of an address before it asks.
        let url = try #require(URL(string: address)).standardized

        #expect(PageFile(url)?.place == place)
        #expect(PageFile(url)?.mimeType == mimeType)
    }

    @Test(arguments: [
        "portal-page://page/", "portal-page://page/data.json", "portal-page://page/.env", "portal-page://page/notes.txt", "portal-page://page/other.html",
        "portal-page://page/.git/logo.png", "portal-page://page/a/.b/c.css", "portal-page://page/.png",
        "portal-page://page/../a.png", "portal-page://page/a/%2E%2E/%2E%2E/b.png", "portal-page://page/a%2F..%2F..%2Fb.png", "portal-page://page/%2E%2E%2Fb.png",
        "portal-page://page//etc/a.png", "portal-page://page/%2Fetc%2Fa.png", "portal-page://page/secret.txt%00.png", "portal-page://page/a%0Ab.png",
        "portal-page://other/a.png", "portal-page://me@page/a.png", "portal-page://page:80/a.png", "https://page/a.png", "file:///a.png",
    ])
    func aDifferentAddressGivesNoFile(address: String) throws {
        #expect(PageFile(try #require(URL(string: address))) == nil)
    }

    @Test func onlyAScriptAStyleAndAFontAreForAModule() throws {
        let image = try #require(PageFile(place: "a.png"))
        let script = try #require(PageFile(place: "a.js"))

        #expect(image.headers(size: 3) == ["Content-Type": "image/png", "Content-Length": "3", "X-Content-Type-Options": "nosniff"])
        #expect(script.headers(size: 3)["Access-Control-Allow-Origin"] == "*")
    }

    @Test func aPageWithoutTheInternetMayNameNoOtherPlace() throws {
        let without = try #require(PageFile.headersOfThePage(hasInternet: false)["Content-Security-Policy"])
        let with = try #require(PageFile.headersOfThePage(hasInternet: true)["Content-Security-Policy"])

        #expect(!without.contains("http"))
        #expect(!without.contains("ws"))
        #expect(without.contains("default-src portal-page: data: blob:"))
        #expect(with.contains("connect-src http: https:"))
        #expect(!without.contains("allow-same-origin") && !with.contains("allow-same-origin"))
        #expect(PageFile.headersOfThePage(hasInternet: false)["X-DNS-Prefetch-Control"] == "off")
    }

    @Test(arguments: ["report.html", "my report (2).html", "100%.html", "a#b?.html", "é.html"])
    func thePageHasAnAddressWithItsName(name: String) throws {
        let address = try #require(PageFile.address(ofThePageNamed: name))
        let inside = try #require(URL(string: "\(address.absoluteString)#end"))

        #expect(address.lastPathComponent == name)
        #expect(PageFile(address) == nil)
        #expect(PageFile.isThePage(address, at: address))
        #expect(PageFile.isThePage(inside, at: address))
        #expect(!PageFile.isThePage(try #require(URL(string: "portal-page://page/other.html")), at: address))
    }

    @Test(arguments: [".\u{301}a.png", "a/.\u{301}b/c.png", "a\u{600}/.env.png"])
    func aHiddenNameWithAnAccentStaysHidden(place: String) {
        #expect(PageFile(place: place) == nil)
    }

    @Test(arguments: [
        ("/Users/tim/shop", true), ("/Users/tim/Downloads", true), ("/private/tmp/report", true), ("/Users/timothy", true), ("/Users/other", true),
        ("/Users/tim", false), ("/Users/tim/", false), ("/Users", false), ("/", false),
        ("/System/Volumes/Data/Users/tim/shop", true), ("/Volumes/Backup/Users/tim", true),
        ("/System/Volumes/Data/Users/tim", false), ("/System/Volumes/Data/Users", false), ("/System/Volumes/Data", false), ("/System/Volumes/Data/", false),
        ("/.nofollow/Users/tim", false), ("/.nofollow/System/Volumes/Data/Users/tim", false), ("/.nofollow", false),
    ])
    func theHomeFolderAndTheFoldersAboveItGiveNoFiles(folder: String, gives: Bool) {
        #expect(PageFolder.givesFiles(folder, home: "/Users/tim") == gives)
        #expect(PageFolder.givesFiles(folder, home: "/System/Volumes/Data/Users/tim") == gives)
    }

    @Test(arguments: [
        ("/shop/logo.png", "/shop"), ("/shop/img/big.png", "/shop"), ("/logo.png", "/"),
    ])
    func aFileInTheFolderComes(path: String, folder: String) throws {
        try PageFolder.check(path, isInside: folder, as: #require(PageFile(place: "logo.png")))
    }

    @Test(arguments: [
        ("/secret/logo.png", "/shop"), ("/shopping/logo.png", "/shop"), ("/shop/.env", "/shop"), ("/shop/.git/logo.png", "/shop"),
        ("/shop/notes.txt", "/shop"), ("/shop/app.js", "/shop"), ("/shop", "/shop"), ("", "/shop"),
    ])
    func aLinkToADifferentFileGivesNothing(path: String, folder: String) throws {
        let file = try #require(PageFile(place: "logo.png"))

        #expect(throws: FileOpenError.notFound) { try PageFolder.check(path, isInside: folder, as: file) }
    }
}
