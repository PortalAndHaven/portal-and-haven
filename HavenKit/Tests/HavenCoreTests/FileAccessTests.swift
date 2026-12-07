import Foundation
import Testing
@testable import HavenCore

struct FileAccessTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "haven-file-access-\(UUID().uuidString)", directoryHint: .isDirectory)

    private func file(_ name: String, content: String, permissions: Int = 0o600) throws -> String {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = folder.appending(path: name).path(percentEncoded: false)
        try Data(content.utf8).write(to: URL(filePath: path))
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: path)
        return path
    }

    @Test func aFileThatThisUserCanOpenCanBeRead() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = try file("open.txt", content: "text")

        #expect(FileAccess.canRead(path))
    }

    @Test func aFileThatThisUserCannotOpenCannotBeRead() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = try file("closed.txt", content: "text", permissions: 0o000)

        #expect(!FileAccess.canRead(path))
    }

    @Test func aFileThatDoesNotExistCannotBeRead() {
        #expect(!FileAccess.canRead(folder.appending(path: "missing.txt").path(percentEncoded: false)))
    }

    @Test func aPathWithASpaceCanBeRead() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = try file("two words.txt", content: "text")

        #expect(FileAccess.canRead(path))
    }
}
