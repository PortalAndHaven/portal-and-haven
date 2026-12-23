import Foundation
@testable import HavenAdapters

// A folder for the files of one test. Each test must call `remove`.
struct TestFolder {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appending(path: "haven-adapters-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    var path: String { url.path(percentEncoded: false) }

    func folder(_ name: String) throws -> URL {
        let folder = url.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    func file(_ name: String) -> URL {
        url.appending(path: name, directoryHint: .notDirectory)
    }

    @discardableResult
    func write(_ text: String, to name: String, isProgram: Bool = false) throws -> URL {
        let file = file(name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
        if isProgram {
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path(percentEncoded: false))
        }
        return file
    }

    func text(of name: String) -> String {
        (try? String(contentsOf: file(name), encoding: .utf8)) ?? ""
    }

    func lines(of name: String) -> [String] {
        text(of: name).split(separator: "\n").map(String.init)
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }
}

enum Repository {
    // The folder Adapters of the repository, which the Haven app gets as a resource.
    static var adapters: URL {
        URL(filePath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "Adapters", directoryHint: .isDirectory)
    }

    static func adapter(_ id: String) throws -> Adapter {
        guard let adapter = Adapter.all(in: adapters).first(where: { $0.id == id }) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        return adapter
    }
}

extension ExtensionMarks {
    static let test = ExtensionMarks(haven: "haven-test", tool: URL(filePath: "/Applications/Haven Test.app/Contents/Helpers/haven", directoryHint: .notDirectory))
}
