import Foundation
import Testing
@testable import HavenCore

struct HavenPathsTests {
    private let root = URL(filePath: "/tmp", directoryHint: .isDirectory)
        .appending(path: "haven-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)

    @Test(arguments: [(HavenVariant.release, ".haven"), (HavenVariant.dev, ".haven-dev")])
    func theStandardHomeIsInTheHomeFolderOfTheUser(variant: HavenVariant, folder: String) {
        let paths = HavenPaths.standard(environment: [:], variant: variant)

        #expect(paths.home.path(percentEncoded: false) == FileManager.default.homeDirectoryForCurrentUser.appending(path: folder).path(percentEncoded: false) + "/")
    }

    @Test func theVariableGivesAnotherHome() {
        let paths = HavenPaths.standard(environment: [HavenVariable.home: "/tmp/other"])

        #expect(paths.home.path(percentEncoded: false) == "/tmp/other/")
    }

    @Test(arguments: [(HavenVariant.release, "Haven"), (HavenVariant.dev, "Haven Dev")])
    func theStandardStateFolderIsInApplicationSupport(variant: HavenVariant, folder: String) {
        let paths = HavenPaths.standard(environment: [:], variant: variant)

        #expect(paths.support.path(percentEncoded: false) == FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/\(folder)").path(percentEncoded: false) + "/")
    }

    // A restart of the Mac empties the temporary folder, and not the home folder.
    @Test(arguments: [(HavenVariant.release, ".haven/files"), (HavenVariant.dev, ".haven-dev/files")])
    func theFolderOfTheFilesIsInTheHomeFolderOfTheUser(variant: HavenVariant, folder: String) {
        let paths = HavenPaths.standard(environment: [:], variant: variant)

        #expect(paths.files.path(percentEncoded: false) == FileManager.default.homeDirectoryForCurrentUser.appending(path: folder).path(percentEncoded: false) + "/")
    }

    @Test func theVariableGivesAStateFolderInsideTheOtherHome() {
        let paths = HavenPaths.standard(environment: [HavenVariable.home: "/tmp/other"])

        #expect(paths.support.path(percentEncoded: false) == "/tmp/other/support/")
        #expect(paths.files.path(percentEncoded: false) == "/tmp/other/files/")
        #expect(paths == HavenPaths(home: URL(filePath: "/tmp/other", directoryHint: .isDirectory)))
    }

    @Test func aSocketPathGivesItsSessionBack() {
        let paths = HavenPaths(home: root)
        let id = SessionID.random()

        #expect(paths.sessionID(ofSocket: paths.socket(for: id)) == id)
        #expect(paths.sessionID(ofSocket: paths.run.appending(path: "notes.txt")) == nil)
    }

    @Test func onlyOldLogsOfEndedSessionsAreRemoved() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = HavenPaths(home: root)
        try paths.prepare()
        let old = SessionID.random()
        let recent = SessionID.random()
        let running = SessionID.random()
        for id in [old, recent, running] {
            try Data("log".utf8).write(to: paths.log(for: id))
        }
        try Data().write(to: paths.socket(for: running))
        let tenDaysAgo = Date.now.addingTimeInterval(-10 * 24 * 60 * 60)
        for id in [old, running] {
            try FileManager.default.setAttributes([.modificationDate: tenDaysAgo], ofItemAtPath: paths.log(for: id).path(percentEncoded: false))
        }

        paths.removeLogs(olderThan: 7 * 24 * 60 * 60)

        let left = try FileManager.default.contentsOfDirectory(atPath: paths.logs.path(percentEncoded: false)).sorted()
        #expect(left == ["\(recent.rawValue).log", "\(running.rawValue).log"].sorted())
    }

    @Test func theFoldersAreOnlyForTheUser() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = HavenPaths(home: root)

        try paths.prepare()

        for folder in [paths.home, paths.run, paths.logs] {
            let attributes = try FileManager.default.attributesOfItem(atPath: folder.path(percentEncoded: false))
            #expect(attributes[.posixPermissions] as? Int == 0o700)
        }
    }
}
