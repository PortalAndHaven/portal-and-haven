import Foundation
import HavenCore
import HavenWire

// A file that the page in an HTML file may load from the Mac with Haven: an image, a style sheet, a
// script or a font in the folder of the HTML file or below it.
//
// The page has an address of its own, such as `portal-page://page/report.html`. So "css/style.css" in the
// page becomes `portal-page://page/css/style.css`.
public struct PageFile: Equatable, Sendable {
    public static let scheme = "portal-page"
    private static let host = "page"

    // The kinds of files that a page shows or uses. A different file, such as a table or a text with a
    // password, never goes to a page.
    private static let mimeTypes = [
        "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif", "webp": "image/webp", "avif": "image/avif", "heic": "image/heic",
        "svg": "image/svg+xml", "ico": "image/x-icon", "bmp": "image/bmp",
        "css": "text/css; charset=utf-8",
        "js": "text/javascript; charset=utf-8", "mjs": "text/javascript; charset=utf-8",
        "woff": "font/woff", "woff2": "font/woff2", "ttf": "font/ttf", "otf": "font/otf",
    ]

    // The place in the folder of the HTML file, such as "css/style.css".
    public let place: String
    public let mimeType: String

    // Nil for an address of a different kind of file, of a hidden file and of a file outside the folder.
    public init?(_ address: URL) {
        guard address.scheme?.lowercased() == Self.scheme, address.host() == Self.host, address.user() == nil, address.port == nil else {
            return nil
        }
        self.init(place: String(address.path(percentEncoded: false).dropFirst()))
    }

    init?(place: String) {
        // In bytes, as macOS reads a path. In Swift, "." or "/" with an accent is a different character.
        let steps = Array(place.utf8).split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false)
        guard
            steps.allSatisfy({ !$0.isEmpty && $0.first != UInt8(ascii: ".") }),
            !place.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }),
            let mimeType = Self.mimeTypes[(place as NSString).pathExtension.lowercased()]
        else {
            return nil
        }
        self.place = place
        self.mimeType = mimeType
    }

    public static func address(ofThePageNamed name: String) -> URL? {
        var address = URLComponents()
        address.scheme = scheme
        address.host = host
        address.path = "/\(name)"
        return address.url
    }

    // A link inside the page leads to the same address with a place behind "#".
    public static func isThePage(_ url: URL, at address: URL) -> Bool {
        url.absoluteString.prefix { $0 != "#" && $0 != "?" } == address.absoluteString
    }

    // The page has no origin, as a file that a browser opens. So it shows an image next to it, and its
    // scripts cannot read the bytes of that image. It also reads no file with `fetch`.
    //
    // Without the internet, the page may only use what is in the file and next to it. The content rules and the
    // proxy stop the rest too. This header still counts when a new version of WebKit has a way around those.
    public static func headersOfThePage(hasInternet: Bool) -> [String: String] {
        let sandbox = "sandbox allow-scripts allow-forms allow-popups allow-modals"
        let sources = hasInternet
            ? "connect-src http: https: ws: wss: data: blob:"
            : "default-src \(scheme): data: blob: 'unsafe-inline' 'unsafe-eval'; connect-src data: blob:; form-action 'none'"
        return [
            "Content-Type": "text/html; charset=utf-8",
            "Content-Security-Policy": "\(sandbox); \(sources)",
            "X-DNS-Prefetch-Control": hasInternet ? "on" : "off",
        ]
    }

    public func headers(size: Int) -> [String: String] {
        var headers = ["Content-Type": mimeType, "Content-Length": "\(size)", "X-Content-Type-Options": "nosniff"]
        // Without this, WebKit loads no module and no font for a page that has no origin.
        if !mimeType.hasPrefix("image/") {
            headers["Access-Control-Allow-Origin"] = "*"
        }
        return headers
    }
}

// The folder of an HTML file on the Mac with Haven.
public struct PageFolder: Sendable {
    public typealias Take = @Sendable (LinkFilePiece) async throws -> Void

    private let readFile: @Sendable (PageFile, @escaping Take) async throws -> Void

    // Nil when Haven did not tell where the file is.
    public init?(of file: OpenedFile, in session: SessionID, on connection: HavenConnection) {
        guard let path = file.path, path.hasPrefix("/") else {
            return nil
        }
        // Haven resolves each link in a path with a step such as ".". So the answer tells where a folder and
        // a file really are.
        let folder = (path as NSString).deletingLastPathComponent
        let realFolder = RealFolder {
            let folder = try await connection.fullPath(of: "\(folder)/.", in: session)
            guard Self.givesFiles(folder, home: try await connection.fullPath(of: "~/.", in: session)) else {
                throw FileOpenError.notFound
            }
            return folder
        }
        readFile = { file, take in
            let folder = try await realFolder.path()
            let path = "\(folder)/./\(file.place)"
            // Haven must not read a file outside the folder at all. So its place comes first.
            try Self.check(try await connection.fullPath(of: path, in: session), isInside: folder, as: file)
            var isChecked = false
            try await connection.read(path, of: session) { piece in
                // Only the first piece has the path. All pieces are of one version of one file.
                if !isChecked {
                    try Self.check(piece.path ?? "", isInside: folder, as: file)
                    isChecked = true
                }
                try await take(piece)
            }
        }
    }

    // With the internet on, a page can send away what a script in its folder gives it. In the home folder,
    // that would be the scripts of all projects. A report with files of its own has a folder of its own.
    static func givesFiles(_ folder: String, home: String) -> Bool {
        let folder = withoutTheDataVolume(folder)
        // macOS has special folders such as "/.nofollow", and each file has a second path in them.
        guard !folder.utf8.starts(with: "/.".utf8) else {
            return false
        }
        return !withoutTheDataVolume(home).utf8.starts(with: folder.utf8)
    }

    // "/System/Volumes/Data/Users/tim" is the same folder as "/Users/tim", and `realpath` keeps both. The
    // result ends with a "/".
    private static func withoutTheDataVolume(_ folder: String) -> String {
        let volume = "/System/Volumes/Data/"
        let folder = folder.hasSuffix("/") ? folder : "\(folder)/"
        guard folder.utf8.starts(with: volume.utf8) else {
            return folder
        }
        return "/\(String(decoding: folder.utf8.dropFirst(volume.utf8.count), as: UTF8.self))"
    }

    #if DEBUG
    // For the launch argument that shows a file with no session.
    public init(on thisDevice: URL) {
        readFile = { file, take in
            let folder = thisDevice.resolvingSymlinksInPath()
            let url = folder.appending(path: file.place).resolvingSymlinksInPath()
            try Self.check(url.path(percentEncoded: false), isInside: folder.path(percentEncoded: false), as: file)
            let bytes = try Data(contentsOf: url)
            try await take(LinkFilePiece(request: 0, name: url.lastPathComponent, size: bytes.count, version: "", bytes: bytes, isLast: true))
        }
    }
    #endif

    public func read(_ file: PageFile, take: @escaping Take) async throws {
        try await readFile(file, take)
    }

    // A link with the name "logo.png" can lead to each file of the Mac. So the file behind it follows the
    // same rules.
    static func check(_ path: String, isInside folder: String, as file: PageFile) throws {
        let start = folder.hasSuffix("/") ? folder : "\(folder)/"
        let place = String(decoding: path.utf8.dropFirst(start.utf8.count), as: UTF8.self)
        guard path.utf8.starts(with: start.utf8), PageFile(place: place)?.mimeType == file.mimeType else {
            throw FileOpenError.notFound
        }
    }

    private actor RealFolder {
        private let find: @Sendable () async throws -> String
        private var found: String?

        init(find: @escaping @Sendable () async throws -> String) {
            self.find = find
        }

        func path() async throws -> String {
            if let found {
                return found
            }
            let path = try await find()
            found = path
            return path
        }
    }
}
