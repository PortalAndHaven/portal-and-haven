#if os(macOS)
import Foundation
import Testing
@testable import HavenClient

struct FileOnAMacTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "file-on-a-mac-\(UUID().uuidString)", directoryHint: .isDirectory).resolvingSymlinksInPath()
    private let editor = FileOnAMac.App(runsFiles: false)
    private let terminal = FileOnAMac.App(runsFiles: true)

    private func file(_ name: String, _ bytes: Data = Data("text\n".utf8), permissions: Int = 0o644) throws -> String {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = folder.appending(path: name).path(percentEncoded: false)
        try bytes.write(to: URL(filePath: path))
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: path)
        return path
    }

    private func way(_ path: String, _ app: FileOnAMac.App?) throws -> FileOnAMac.Way {
        try #require(FileOnAMac(at: path)).way(defaultApp: app)
    }

    private let picture = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0])
    private let program = Data([0xCF, 0xFA, 0xED, 0xFE, 0, 0, 0, 0])

    @Test(arguments: ["User.php", "main.ts", "notes.md", ".env", "page.html", "build.sh"])
    func aTextOpensInItsApp(name: String) throws {
        defer { try? FileManager.default.removeItem(at: folder) }

        #expect(try way(try file(name), editor) == .defaultApp)
        #expect(try way(try file(name), nil) == .textApp)
    }

    @Test func aTextThatMacOSWouldRunOpensAsAText() throws {
        defer { try? FileManager.default.removeItem(at: folder) }

        #expect(try way(try file("artisan", Data("#!/usr/bin/env php\n".utf8), permissions: 0o755), editor) == .textApp)
        #expect(try way(try file("run.php", permissions: 0o744), editor) == .textApp)
        #expect(try way(try file("run.sh"), terminal) == .textApp)
        for name in ["run.command", "run.COMMAND", "run.tool", "a.terminal", "a.webloc", "a.inetloc", "a.fileloc", "a.mobileconfig"] {
            #expect(try way(try file(name), editor) == .textApp)
        }
    }

    @Test func aProgramOnlyShowsInFinder() throws {
        defer { try? FileManager.default.removeItem(at: folder) }

        #expect(try way("/bin/ls", editor) == .onlyShow)
        #expect(try way(try file("tool", program), editor) == .onlyShow)
        #expect(try way(try file("image.png", program), editor) == .onlyShow)
        #expect(try way(try file("setup.exe", Data([0x4D, 0x5A, 0, 1])), editor) == .onlyShow)
        #expect(try way(try file("strange", Data([0, 1, 2]), permissions: 0o755), editor) == .onlyShow)
        #expect(try way(try file("data.xyz", Data([0, 1, 2])), terminal) == .onlyShow)
        #expect(try way(try file("data.xyz", Data([0, 1, 2])), nil) == .onlyShow)
        for name in ["a.pkg", "a.dmg", "a.iso", "a.jar", "a.mpkg", "a.xip", "a.webloc"] {
            #expect(try way(try file(name, Data([0, 1, 2])), editor) == .onlyShow)
        }
    }

    @Test func anAppAndAnInstallerFolderOnlyShowInFinder() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["Calculator.app", "a.prefPane", "a.workflow", "a.framework", "a.pkg"] {
            let path = folder.appending(path: name).path(percentEncoded: false)
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)

            #expect(try way(path, editor) == .onlyShow)
        }
        #expect(try way(folder.path(percentEncoded: false), editor) == .defaultApp)
    }

    @Test func aLinkToAnAppCountsAsTheApp() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = folder.appending(path: "Real.app", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let link = folder.appending(path: "notes.txt").path(percentEncoded: false)
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: app.path(percentEncoded: false))
        let alias = folder.appending(path: "alias.txt", directoryHint: .notDirectory)
        try URL.writeBookmarkData(try app.bookmarkData(options: .suitableForBookmarkFile), to: alias)

        #expect(try way(link, editor) == .onlyShow)
        #expect(FileOnAMac(at: link)?.url.lastPathComponent == "Real.app")
        #expect(try way(alias.path(percentEncoded: false), editor) == .onlyShow)
    }

    @Test func anImageAndADocumentOpenInTheirApp() throws {
        defer { try? FileManager.default.removeItem(at: folder) }

        #expect(try way(try file("image.png", picture), editor) == .defaultApp)
        #expect(try way(try file("report.pdf", Data("%PDF-1.7\n".utf8)), editor) == .defaultApp)
        // Each file of a disk of Windows has the permission to run.
        #expect(try way(try file("image.png", picture, permissions: 0o777), editor) == .defaultApp)
    }

    private func wayOfACopy(_ path: String, _ app: FileOnAMac.App?) throws -> FileOnAMac.Way {
        try #require(FileOnAMac(at: path)).way(ofACopyWithDefaultApp: app)
    }

    @Test func aCopyOfAKnownKindOpensInItsApp() throws {
        defer { try? FileManager.default.removeItem(at: folder) }

        for name in ["User.php", "notes.md", "data.json", "data.csv", "page.html", "drawing.svg"] {
            #expect(try wayOfACopy(try file(name), editor) == .defaultApp, "\(name)")
        }
        for name in ["image.png", "photo.heic", "report.pdf", "sound.mp3", "film.mov", "letter.docx", "table.xlsx", "talk.key"] {
            #expect(try wayOfACopy(try file(name, Data([0, 1, 2])), editor) == .defaultApp, "\(name)")
        }
    }

    @Test func aCopyOfADifferentKindDoesNotOpenInItsApp() throws {
        defer { try? FileManager.default.removeItem(at: folder) }

        for name in ["build.zip", "letter.docm", "data.sqlite", "data.xyz", "notes.txt", "a.dmg"] {
            #expect(try wayOfACopy(try file(name, Data([0, 1, 2])), editor) == .onlyShow, "\(name)")
        }
        #expect(try wayOfACopy(try file("image.png", program), editor) == .onlyShow)
        #expect(try wayOfACopy(try file("image.png", picture), terminal) == .onlyShow)
        #expect(try wayOfACopy(try file("computer.rdp-test"), editor) == .textApp)
        #expect(try wayOfACopy(try file("Makefile"), editor) == .textApp)
        #expect(try wayOfACopy(try file("run.command"), editor) == .textApp)
        // A file of this Mac itself opens as a double click in Finder does.
        #expect(try way(try file("build.zip", Data([0, 1, 2])), editor) == .defaultApp)
    }

    @Test func aPlaceWithNoFileGivesNothing() {
        #expect(FileOnAMac(at: "/nothing/here.txt") == nil)
    }

    @Test func aTerminalAppRunsFiles() {
        let terminal: [String: Any] = ["CFBundleIdentifier": "com.example.terminal", "CFBundleDocumentTypes": [["CFBundleTypeRole": "Editor"], ["CFBundleTypeRole": "Shell"]]]

        #expect(FileOnAMac.App(info: terminal) == FileOnAMac.App(runsFiles: true))
        #expect(FileOnAMac.App(info: ["CFBundleIdentifier": "org.python.PythonLauncher"]) == FileOnAMac.App(runsFiles: true))
        #expect(FileOnAMac.App(info: ["CFBundleIdentifier": "com.macromates.TextMate", "CFBundleDocumentTypes": [["CFBundleTypeRole": "Editor"]]]) == FileOnAMac.App(runsFiles: false))
        #expect(FileOnAMac.App(info: [:]) == FileOnAMac.App(runsFiles: false))
    }

    @Test func theTerminalAppOfMacOSRunsFiles() throws {
        let info = try #require(NSDictionary(contentsOfFile: "/System/Applications/Utilities/Terminal.app/Contents/Info.plist") as? [String: Any])

        #expect(FileOnAMac.App(info: info).runsFiles)
    }

    @Test func onlyTextMateGetsALinkWithTheLine() {
        let file = FileOnAMac(url: URL(filePath: "/Users/someone/My notes/a&b=c+d%€#1.php"), content: .text)

        #expect(file.link(toLine: 12, inAppWithID: "com.macromates.TextMate")?.absoluteString == "txmt://open?url=file:///Users/someone/My%20notes/a%26b%3Dc%2Bd%25%E2%82%AC%231.php&line=12")
        #expect(file.link(toLine: nil, inAppWithID: "com.macromates.TextMate") == nil)
        #expect(file.link(toLine: 12, inAppWithID: "com.apple.TextEdit") == nil)
        #expect(file.link(toLine: 12, inAppWithID: nil) == nil)
    }
}
#endif
