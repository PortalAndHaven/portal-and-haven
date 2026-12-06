import Darwin
import Foundation
import Testing
@testable import HavenCore

struct UnixSocketTests {
    private let folder = URL(filePath: "/tmp", directoryHint: .isDirectory)
        .appending(path: "haven-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)

    private var socket: URL { folder.appending(path: "test.sock") }

    @Test func aClientConnectsAndTheBytesArrive() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let listener = try UnixSocket.listen(at: socket)
        defer { Descriptor.close(listener) }

        let client = try UnixSocket.connect(to: socket)
        defer { Descriptor.close(client) }
        let server = try #require(try UnixSocket.accept(listener))
        defer { Descriptor.close(server) }
        try Descriptor.writeAll(client, Array("hello".utf8))
        Descriptor.waitUntilReadable(server)
        var buffer = [UInt8](repeating: 0, count: 16)
        let result = Descriptor.read(server, into: &buffer)

        #expect(result == .bytes(5))
        #expect(Array(buffer[..<5]) == Array("hello".utf8))
        #expect(UnixSocket.peerIsCurrentUser(server))
    }

    @Test func theSocketFileIsOnlyForTheUser() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let listener = try UnixSocket.listen(at: socket)
        defer { Descriptor.close(listener) }

        let attributes = try FileManager.default.attributesOfItem(atPath: socket.path(percentEncoded: false))

        #expect(attributes[.posixPermissions] as? Int == 0o600)
    }

    @Test func aSocketThatListensLeavesOnlyItsOwnFile() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let listener = try UnixSocket.listen(at: socket)
        defer { Descriptor.close(listener) }

        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)) == [socket.lastPathComponent])
    }

    @Test func aNewSocketTakesThePlaceOfAnOldFile() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let old = try UnixSocket.listen(at: socket)
        Descriptor.close(old)

        let listener = try UnixSocket.listen(at: socket)
        defer { Descriptor.close(listener) }
        let client = try UnixSocket.connect(to: socket)
        defer { Descriptor.close(client) }

        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)) == [socket.lastPathComponent])
    }

    @Test func noWaitingClientGivesNil() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let listener = try UnixSocket.listen(at: socket)
        defer { Descriptor.close(listener) }

        #expect(try UnixSocket.accept(listener) == nil)
    }

    @Test func aPathThatIsTooLongGivesAnError() {
        let long = folder.appending(path: String(repeating: "a", count: 120) + ".sock")

        #expect(throws: UnixSocketError.self) {
            _ = try UnixSocket.listen(at: long)
        }
    }

    @Test func aConnectToNothingGivesAnError() {
        #expect(throws: SystemError.self) {
            _ = try UnixSocket.connect(to: socket)
        }
    }
}
