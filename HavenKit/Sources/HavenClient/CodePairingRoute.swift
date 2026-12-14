import Darwin
import Foundation
import HavenCore
import HavenLink
import HavenNoise
import HavenWire

public enum CodePairingRouteError: Error, Equatable {
    // No Mac took the connection, or the connection broke.
    case notReachable
    // The Mac closed the connection without an answer. No code works there now, or the code that
    // the user typed is not the code that Haven shows.
    case notAccepted
    // The Mac that answered does not have the code. It is not the Haven that shows the code.
    case notTheHaven
}

// The way of a Mac to a Haven on a different Mac, with the code of 6 numbers of "Add a device".
public enum CodePairingRoute {
    private static let connectTime: Int32 = 3000
    private static let answerTime: Int32 = 5000

    // Does the exchange with the Haven at this address. The result is what a QR code gives an
    // iPhone. The pairing of a new device with that result must start at once: Haven keeps its
    // pairing code for one minute and for one connection.
    //
    // A wrong code gives `notAccepted`. Haven tells a Mac no reason.
    public static func invitation(address: NetworkAddress, port: UInt16, code: String) throws -> PairingInvitation {
        let network: Int32
        do {
            network = try TCPSocket.connect(to: address, port: port, milliseconds: connectTime)
        } catch {
            throw CodePairingRouteError.notReachable
        }
        defer { Descriptor.close(network) }

        var client = CodePairingClient(code: code)
        do {
            try write(try client.opening(), to: network)
            let offer = try message(from: network, length: CodePairing.offerLength)
            try write(try client.answer(offer: offer), to: network)
            return try client.invitation(result: try message(from: network, length: nil))
        } catch let error as CodePairingRouteError {
            throw error
        } catch {
            throw CodePairingRouteError.notTheHaven
        }
    }

    private static func write(_ bytes: [UInt8], to descriptor: Int32) throws {
        do {
            try Descriptor.writeAll(descriptor, bytes)
        } catch {
            throw CodePairingRouteError.notReachable
        }
    }

    // One message of Haven, without its length. With `length`, a message of a different length
    // is not from a Haven.
    private static func message(from descriptor: Int32, length: Int?) throws -> [UInt8] {
        let prefix = try read(NoiseFrame.lengthBytes, from: descriptor)
        let count = Int(prefix[0]) << 8 | Int(prefix[1])
        guard count == length ?? count, count <= CodePairing.largestResultLength else {
            throw CodePairingRouteError.notTheHaven
        }
        return try read(count, from: descriptor)
    }

    private static func read(_ count: Int, from descriptor: Int32) throws -> [UInt8] {
        var result: [UInt8] = []
        while result.count < count {
            guard Descriptor.waitUntilReadable(descriptor, milliseconds: answerTime) else {
                throw CodePairingRouteError.notReachable
            }
            var rest = [UInt8](repeating: 0, count: count - result.count)
            switch Descriptor.read(descriptor, into: &rest) {
            case .bytes(let read):
                result += rest[..<read]
            case .wouldBlock:
                continue
            case .closed:
                throw CodePairingRouteError.notAccepted
            case .failed:
                throw CodePairingRouteError.notReachable
            }
        }
        return result
    }
}
