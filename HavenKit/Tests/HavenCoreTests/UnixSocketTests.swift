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

    // True when a write to this socket gives an error after the other side closed. Without the
    // setting, such a write ends the process.
    private func isSafeForAWrite(_ fd: Int32) -> Bool {
        var value: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        return getsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &value, &length) == 0 && value != 0
    }

    @Test func theSocketOfAClientThatAlreadyClosedIsSafeForAWrite() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let listener = try UnixSocket.listen(at: socket)
        defer { Descriptor.close(listener) }
        let client = try UnixSocket.connect(to: socket)
        Descriptor.close(client)

        let server = try #require(try UnixSocket.accept(listener))
        defer { Descriptor.close(server) }

        #expect(isSafeForAWrite(server))
    }

    // The other side closes each connection at once. In a few of many connections it closes
    // before the client could set anything on its socket.
    @Test func theSocketOfAClientIsSafeForAWriteWhenTheOtherSideClosesAtOnce() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let listener = try UnixSocket.listen(at: socket)
        let server = Thread {
            while Descriptor.waitUntilReadable(listener, milliseconds: 2000) {
                guard let taken = try? UnixSocket.accept(listener) else {
                    continue
                }
                Descriptor.close(taken)
            }
        }
        server.start()
        defer { Descriptor.close(listener) }

        var connections = 0
        var unsafeSockets = 0
        let end = Date.now.addingTimeInterval(30)
        while connections < 20_000, Date.now < end {
            // The socket refuses a client while its queue is full.
            guard let client = try? UnixSocket.connect(to: socket) else {
                usleep(200)
                continue
            }
            connections += 1
            if !isSafeForAWrite(client) {
                unsafeSockets += 1
            }
            Descriptor.close(client)
        }

        #expect(connections == 20_000)
        #expect(unsafeSockets == 0)
    }
}
