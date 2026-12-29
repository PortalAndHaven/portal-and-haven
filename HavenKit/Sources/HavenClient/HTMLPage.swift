import Foundation

// The page in an HTML file. The viewer runs its scripts, and the page has no internet until the user
// turns it on.
public struct HTMLPage: Equatable, Sendable {
    public let text: String
    // The page loads something from the internet, such as a chart library. This looks only at the text of
    // the file. So it misses an address that a script puts together.
    public let needsTheInternet: Bool

    public init(_ text: String) {
        self.text = text
        needsTheInternet = Self.loadsFromTheInternet(text)
    }

    // Each pattern has a limit for what it repeats. Without one, a small file that somebody made for it
    // keeps the viewer busy for minutes.
    private static let address = #"(?:https?:|wss?:)?//"#
    private static let space = #"\s{0,20}"#
    private static let insideAMark = "[^<>]{0,2000}?"

    // A link to a page and the name of a namespace load nothing.
    private static let loadsInTheMarks = [
        #"<(?:script|img|iframe|frame|video|audio|source|track|embed|input|object|image|use)\b\#(insideAMark)\s(?:src|srcset|poster|data|href|xlink:href)\#(space)=\#(space)["']?\#(space)\#(address)"#,
        #"<link\b(?=\#(insideAMark)\srel\#(space)=\#(space)["']?[^"'<>]{0,100}?(?:stylesheet|preload))\#(insideAMark)\shref\#(space)=\#(space)["']?\#(space)\#(address)"#,
        #"\burl\(\#(space)["']?\#(space)\#(address)"#,
        #"@import\#(space)["']\#(space)\#(address)"#,
    ]

    private static let loadsInAScript = [
        #"\b(?:fetch|import|importScripts|WebSocket|EventSource|Worker|sendBeacon)\#(space)\(\#(space)["'`]\#(address)"#,
        #"\b(?:from|import)\#(space)["'`]\#(address)"#,
        #"\.open\(\#(space)["'`]\w{1,20}["'`]\#(space),\#(space)["'`]\#(address)"#,
        #"\.(?:src|href)\#(space)=\#(space)["'`]\#(address)"#,
    ]

    private static let addressInAMapOfModules = #":\#(space)"\#(address)"#
    private static let mapOfModules = #"\btype\#(space)=\#(space)["']?importmap\b"#

    private static func loadsFromTheInternet(_ text: String) -> Bool {
        guard text.contains("//") else {
            return false
        }
        // An image or a font in the file itself can be most of its text.
        let shorter = text.replacingOccurrences(of: ";base64,[A-Za-z0-9+/=]+", with: "", options: .regularExpression)
        let marks = withoutComments(NSMutableString(string: shorter))
        if loadsInTheMarks.contains(where: { has($0, in: marks) }) {
            return true
        }
        let (scripts, maps) = scripts(in: marks)
        return loadsInAScript.contains { has($0, in: scripts) } || has(addressInAMapOfModules, in: maps)
    }

    // A "<!--" with no end can be in a script, where it starts no comment of the page. So the rest counts.
    private static func withoutComments(_ text: NSString) -> NSString {
        let rest = NSMutableString()
        var place = 0
        while let start = find("<!--", in: text, from: place) {
            rest.append(text.substring(with: NSRange(location: place, length: start.location - place)))
            place = start.location
            guard let end = find("-->", in: text, from: NSMaxRange(start)) else {
                break
            }
            place = NSMaxRange(end)
        }
        rest.append(text.substring(from: place))
        return rest
    }

    // The text of all scripts together, and the text of the maps that give a module its address.
    private static func scripts(in text: NSString) -> (scripts: NSString, maps: NSString) {
        let scripts = NSMutableString()
        let maps = NSMutableString()
        var place = 0
        while let start = find("<script", in: text, from: place), let body = find(">", in: text, from: NSMaxRange(start)) {
            let end = find("</script", in: text, from: NSMaxRange(body)) ?? NSRange(location: text.length, length: 0)
            let mark = text.substring(with: NSRange(location: start.location, length: min(2000, body.location - start.location)))
            let script = text.substring(with: NSRange(location: NSMaxRange(body), length: end.location - NSMaxRange(body)))
            (has(mapOfModules, in: mark as NSString) ? maps : scripts).append("\(script)\n")
            place = NSMaxRange(end)
        }
        return (scripts, maps)
    }

    private static func find(_ words: String, in text: NSString, from place: Int) -> NSRange? {
        let range = text.range(of: words, options: .caseInsensitive, range: NSRange(location: place, length: text.length - place))
        return range.location == NSNotFound ? nil : range
    }

    private static func has(_ pattern: String, in text: NSString) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]).location != NSNotFound
    }
}

// What a page may load, in the form of the content rules of WebKit. WebKit reads no "|" and no "{2}" in
// a pattern. It refuses the complete list for one rule that it cannot read.
public enum HTMLPageRules {
    // Only what is in the file itself and in the files next to it.
    public static let withoutTheInternet = list(
        blocked: [".*"],
        allowed: ["^about:", "^data:", "^blob:", filesNextToThePage]
    )

    private static let filesNextToThePage = "^\(PageFile.scheme)://page/"

    // The internet, and no device of the network at home. Portal may reach that network, because it
    // connects to Haven there. A page has no reason for it.
    public static let withTheInternet = list(
        blocked: [
            "^[a-z]+://[^/]*@",
            // A name with no dot, such as "nas" or "localhost".
            "^[a-z]+://[^./]+[.]?[:/]",
            "^[a-z]+://[^/]*[.]local[.]?[:/]",
            "^[a-z]+://[[]",
            "^[a-z]+://0[.]",
            "^[a-z]+://10[.]",
            "^[a-z]+://127[.]",
            "^[a-z]+://169[.]254[.]",
            "^[a-z]+://172[.]1[6-9][.]",
            "^[a-z]+://172[.]2[0-9][.]",
            "^[a-z]+://172[.]3[01][.]",
            "^[a-z]+://192[.]168[.]",
            "^[a-z]+://100[.]6[4-9][.]",
            "^[a-z]+://100[.][7-9][0-9][.]",
            "^[a-z]+://100[.]1[01][0-9][.]",
            "^[a-z]+://100[.]12[0-7][.]",
        ],
        allowed: [filesNextToThePage]
    )

    // The same network for a proxy. WebKit reads no rules after a server sends a request to a different
    // address, and then only the proxy counts.
    public static let networkAtHome = [
        "local", "localhost", "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "100.64.0.0/10", "169.254.0.0/16", "127.0.0.0/8", "fc00::/7", "fe80::/10",
    ]

    // The patterns have no quote and no backslash, so each one is a JSON text as it is.
    private static func list(blocked: [String], allowed: [String]) -> String {
        // A frame in the page can be of a different website. It gets no file of the Mac.
        let inAFrame = rule("block", for: "^\(PageFile.scheme):", more: #","load-context":["child-frame"]"#)
        let rules = blocked.map { rule("block", for: $0) } + allowed.map { rule("ignore-previous-rules", for: $0) } + [inAFrame]
        return "[\(rules.joined(separator: ","))]"
    }

    private static func rule(_ action: String, for pattern: String, more: String = "") -> String {
        #"{"trigger":{"url-filter":"\#(pattern)"\#(more)},"action":{"type":"\#(action)"}}"#
    }
}
