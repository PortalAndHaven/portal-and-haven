import Foundation
import Testing
import WebKit
@testable import HavenClient

struct HTMLPageTests {
    @Test(arguments: [
        "<script src=\"https://cdn.example.com/chart.js\"></script>",
        "<SCRIPT async\n src='//cdn.example.com/chart.js'></SCRIPT>",
        "<img alt=\"a\" src=https://example.com/a.png>",
        "<img srcset=\"https://example.com/a.png 2x\">",
        "<link href=\"https://fonts.example.com/css\" rel=\"stylesheet\">",
        "<style>body { background: url( 'https://example.com/a.png' ) }</style>",
        "<style>@import \"https://example.com/a.css\";</style>",
        "<svg><image xlink:href=\"http://example.com/a.png\"/></svg>",
        "<script>fetch(\"https://api.example.com/v1\")</script>",
        "<script type=\"module\">import * as d3 from 'https://example.com/d3'</script>",
        "<script>const x = new XMLHttpRequest(); x.open('GET', 'https://example.com')</script>",
        "<script>new WebSocket(`wss://example.com`)</script>",
        "<script>image.src = \"https://example.com/a.png\"</script>",
        "<script type=\"importmap\">{\"imports\": {\"three\": \"https://example.com/three.js\"}}</script>",
        "<script>one()</script><script>import('https://example.com/a.js')",
        "<script>const start = \"<!--\"</script><script src=\"https://example.com/a.js\"></script>",
    ])
    func aPageThatLoadsFromTheInternetNeedsIt(text: String) {
        #expect(HTMLPage(text).needsTheInternet)
    }

    @Test(arguments: [
        "<h1>Payment retries</h1>",
        "<a href=\"https://example.com\">A link</a>",
        "<svg xmlns=\"http://www.w3.org/2000/svg\"><use href=\"#a\"/></svg>",
        "<!DOCTYPE html PUBLIC \"-//W3C//DTD XHTML 1.0 Strict//EN\" \"http://www.w3.org/TR/xhtml1/DTD/xhtml1-strict.dtd\">",
        "<link rel=\"canonical\" href=\"https://example.com/page\">",
        "<img src=\"data:image/png;base64,AA//AA\"><img src=\"chart.png\">",
        "<!-- <script src=\"https://example.com/a.js\"></script> -->",
        "<pre>&lt;script src=\"https://example.com/a.js\"&gt; and fetch(\"https://example.com\")</pre>",
        "<script>// a comment\nconst page = \"https://example.com\"; draw(page)</script>",
        "<style>a { background: url(\"data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg'/%3E\") }</style>",
    ])
    func aPageWithOnlyLinksDoesNotNeedTheInternet(text: String) {
        #expect(!HTMLPage(text).needsTheInternet)
    }

    // A file that somebody made for it must not keep the viewer busy.
    @Test(arguments: [
        "<img src=\"data:image/png;base64,\(String(repeating: "ABCD//efgh", count: 900_000))\">",
        String(repeating: "<img ", count: 200_000),
        String(repeating: "<link rel=", count: 100_000),
        String(repeating: "<!--", count: 250_000),
        String(repeating: "<script>", count: 125_000),
        String(repeating: "<script></script>", count: 60_000),
        "<style>url(\(String(repeating: " ", count: 1_000_000))",
        "<script>\(String(repeating: ".open('", count: 150_000))",
    ])
    func aLargePageIsReadInAMoment(text: String) {
        let time = ContinuousClock().measure {
            #expect(!HTMLPage("//\(text)").needsTheInternet)
        }

        #expect(time < .seconds(10))
    }
}

// WebKit refuses a complete list for one pattern that it cannot read. The page would then have no rules.
@MainActor
struct HTMLPageRulesTests {
    @Test(arguments: [HTMLPageRules.withoutTheInternet, HTMLPageRules.withTheInternet])
    func webKitReadsEachList(rules: String) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let store = try #require(WKContentRuleListStore(url: folder))

        let list = try await store.compileContentRuleList(forIdentifier: "test", encodedContentRuleList: rules)

        #expect(list != nil)
    }

    @Test func eachListIsAJSONText() throws {
        for (rules, count) in [(HTMLPageRules.withoutTheInternet, 6), (HTMLPageRules.withTheInternet, 18)] {
            let list = try JSONSerialization.jsonObject(with: Data(rules.utf8)) as? [Any]
            #expect(list?.count == count)
        }
    }
}
