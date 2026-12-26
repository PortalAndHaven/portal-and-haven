import Darwin
import Foundation
import Testing
@testable import HavenCore

struct NetworkAddressTests {
    @Test func anAddressBecomesTextAndBack() throws {
        let address = try #require(NetworkAddress("192.168.1.20"))

        #expect(address.description == "192.168.1.20")
        #expect(address.value == 0xC0A8_0114)
    }

    @Test(arguments: ["", "192.168.1", "192.168.1.300", "example.com", "fe80::1"])
    func textThatIsNoAddressIsRefused(_ text: String) {
        #expect(NetworkAddress(text) == nil)
    }

    @Test(arguments: ["10.0.0.1", "10.255.255.255", "172.16.0.1", "172.31.255.255", "192.168.0.1", "192.168.255.255", "100.64.0.10", "100.127.255.255"])
    func anAddressOfAHomeNetworkOrAVPNIsPrivate(_ text: String) throws {
        #expect(try #require(NetworkAddress(text)).isPrivate)
    }

    @Test(arguments: ["8.8.8.8", "172.15.255.255", "172.32.0.1", "192.167.1.1", "192.169.1.1", "100.63.255.255", "100.128.0.1", "169.254.10.10", "127.0.0.1", "0.0.0.0"])
    func eachOtherAddressIsNotPrivate(_ text: String) throws {
        #expect(try #require(NetworkAddress(text)).isPrivate == false)
    }

    @Test func theMacItselfIsNotPrivateButItIsKnown() throws {
        #expect(try #require(NetworkAddress("127.0.0.1")).isLoopback)
        #expect(try #require(NetworkAddress("127.9.9.9")).isLoopback)
        #expect(try #require(NetworkAddress("128.0.0.1")).isLoopback == false)
    }

    @Test func anAddressIsTextInJSON() throws {
        let address = try #require(NetworkAddress("10.0.0.5"))

        let data = try JSONEncoder().encode([address])

        #expect(String(decoding: data, as: UTF8.self) == "[\"10.0.0.5\"]")
        #expect(try JSONDecoder().decode([NetworkAddress].self, from: data) == [address])
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode([NetworkAddress].self, from: Data("[\"nothing\"]".utf8))
        }
    }

    @Test func eachCurrentAddressOfTheMacIsPrivate() {
        for local in LocalAddress.current() {
            #expect(local.address.isPrivate)
            #expect(!local.interface.isEmpty)
        }
    }
}

struct TCPSocketTests {
    private let loopback = NetworkAddress("127.0.0.1")!

    @Test(arguments: ["0.0.0.0", "8.8.8.8", "169.254.1.1"])
    func aSocketDoesNotListenOnAnAddressThatIsNotPrivate(_ text: String) throws {
        let address = try #require(NetworkAddress(text))

        #expect(throws: TCPSocketError.notPrivate(address)) {
            _ = try TCPSocket.listen(on: address, port: 0)
        }
    }

    @Test func aClientConnectsAndTheListenerKnowsItsAddress() throws {
        let listener = try TCPSocket.listen(on: loopback, port: 0)
        defer { Descriptor.close(listener) }
        let port = try TCPSocket.port(of: listener)
        #expect(try TCPSocket.accept(listener) == nil)

        let client = try TCPSocket.connect(to: loopback, port: port, milliseconds: 2000)
        defer { Descriptor.close(client) }
        Descriptor.waitUntilReadable(listener, milliseconds: 2000)
        let accepted = try #require(try TCPSocket.accept(listener))
        defer { Descriptor.close(accepted.descriptor) }
        try Descriptor.writeAll(client, [1, 2, 3])
        Descriptor.waitUntilReadable(accepted.descriptor, milliseconds: 2000)
        var buffer = [UInt8](repeating: 0, count: 16)
        let read = Descriptor.read(accepted.descriptor, into: &buffer)

        #expect(port != 0)
        #expect(accepted.peer == loopback)
        #expect(read == .bytes(3))
        #expect(Array(buffer[..<3]) == [1, 2, 3])
    }

    // Without the setting, a write to a socket whose other side closed ends the process.
    @Test func theSocketOfADeviceThatAlreadyClosedIsSafeForAWrite() throws {
        let listener = try TCPSocket.listen(on: loopback, port: 0)
        defer { Descriptor.close(listener) }
        let client = try TCPSocket.connect(to: loopback, port: try TCPSocket.port(of: listener), milliseconds: 2000)
        var clientSetting: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        getsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &clientSetting, &length)
        Descriptor.close(client)
        Descriptor.waitUntilReadable(listener, milliseconds: 2000)

        let accepted = try #require(try TCPSocket.accept(listener))
        defer { Descriptor.close(accepted.descriptor) }
        var setting: Int32 = 0
        getsockopt(accepted.descriptor, SOL_SOCKET, SO_NOSIGPIPE, &setting, &length)

        #expect(clientSetting != 0)
        #expect(setting != 0)
    }

    @Test func portalFindsALostConnectionSoonerThanHaven() throws {
        let listener = try TCPSocket.listen(on: loopback, port: 0)
        defer { Descriptor.close(listener) }
        let portal = try TCPSocket.connect(to: loopback, port: try TCPSocket.port(of: listener), milliseconds: 2000)
        defer { Descriptor.close(portal) }
        Descriptor.waitUntilReadable(listener, milliseconds: 2000)
        let haven = try #require(try TCPSocket.accept(listener)).descriptor
        defer { Descriptor.close(haven) }

        func secondsUntilLost(_ socket: Int32) -> Int32 {
            let values = [TCP_KEEPALIVE, TCP_KEEPINTVL, TCP_KEEPCNT].map { option in
                var value: Int32 = 0
                var length = socklen_t(MemoryLayout<Int32>.size)
                getsockopt(socket, IPPROTO_TCP, option, &value, &length)
                return value
            }
            return values[0] + values[1] * values[2]
        }

        #expect(secondsUntilLost(portal) == 13)
        #expect(secondsUntilLost(haven) == 60)
    }

    // The port that this test gives back can go to a test that runs at the same time, and that
    // test then listens there. So a connect that works says nothing, and the test takes a new port.
    @Test func aConnectToAPortWithoutAListenerFails() throws {
        var wasRefused = false
        for _ in 0..<5 where !wasRefused {
            let listener = try TCPSocket.listen(on: loopback, port: 0)
            let port = try TCPSocket.port(of: listener)
            Descriptor.close(listener)

            do {
                Descriptor.close(try TCPSocket.connect(to: loopback, port: port, milliseconds: 2000))
            } catch is SystemError {
                wasRefused = true
            }
        }

        #expect(wasRefused)
    }

    @Test func theTwoEndsOfAPairReachEachOther() throws {
        let (first, second) = try UnixSocket.pair()
        defer { Descriptor.close(first); Descriptor.close(second) }
        var buffer = [UInt8](repeating: 0, count: 16)

        try Descriptor.writeAll(first, [7, 8])
        let read = Descriptor.read(second, into: &buffer)

        #expect(read == .bytes(2))
        #expect(Array(buffer[..<2]) == [7, 8])
    }
}
