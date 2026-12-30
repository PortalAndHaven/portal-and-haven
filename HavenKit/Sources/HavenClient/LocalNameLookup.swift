import Foundation
import HavenCore
import dnssd

// Finds the addresses that a Mac has now, by its name on the local network, such as
// "MacBook.local". macOS answers for that name itself, so Haven registers nothing. The name stays
// the same when the address changes, for example after the cable of a desk comes out.
//
// The question starts at once. It costs no time while the stored address of the Haven still works.
final class LocalNameLookup: @unchecked Sendable {
    // A Mac on the same network answers in less than a second. A different network gives no answer.
    private static let longestWait: TimeInterval = 2

    private let name: String
    private let queue = DispatchQueue(label: "haven.bonjour.name")
    private let call = BonjourCall()
    private let condition = NSCondition()
    private var found: [BonjourCall.FoundAddress] = []
    private var hasFailed = false
    // The addresses that gave no connection. Only the queue uses the two.
    private var withoutAConnection: Set<NetworkAddress> = []
    private var checkedAgain: Set<NetworkAddress> = []

    // The Haven chooses the name. A name of the internet would tell the owner of that name each time that
    // Portal looks for the Haven. So only the name of a Mac on the local network counts.
    static func isOnTheLocalNetwork(_ name: String) -> Bool {
        #if DEBUG
        // The machine of the tests can have no name on a network.
        if name == "localhost" {
            return true
        }
        #endif
        return name.wholeMatch(of: /[A-Za-z0-9-]{1,63}\.local/) != nil
    }

    init?(_ name: String) {
        guard Self.isOnTheLocalNetwork(name) else {
            return nil
        }
        self.name = name
        queue.async { [self] in
            call.onAddress = { [weak self] error, address in
                self?.answered(error, address)
            }
            let error = call.askForTheAddresses(of: name)
            guard error == kDNSServiceErr_NoError, let reference = call.reference else {
                answered(error, nil)
                return
            }
            DNSServiceSetDispatchQueue(reference, queue)
        }
    }

    // An address that is not in `tried`. With `waits`, it gives the answer time to arrive.
    func address(otherThan tried: Set<NetworkAddress>, waits: Bool) -> NetworkAddress? {
        let end = Date.now + Self.longestWait
        return condition.withLock {
            while true {
                if let next = found.first(where: { !tried.contains($0.address) }) {
                    return next.address
                }
                guard waits, !hasFailed, condition.wait(until: end) else {
                    return nil
                }
            }
        }
    }

    // This device can still remember the address from before the change. It then never asks the
    // network, and the new address stays unknown for some minutes.
    func gaveNoConnection(_ address: NetworkAddress) {
        queue.async { [self] in
            withoutAConnection.insert(address)
            condition.withLock { found }.forEach(checkAgainIfNeeded)
        }
    }

    func cancel() {
        queue.async { [call] in
            call.onAddress = nil
            call.stop()
        }
    }

    private func answered(_ error: DNSServiceErrorType, _ answer: BonjourCall.FoundAddress?) {
        condition.withLock {
            if let answer {
                found.append(answer)
            } else {
                hasFailed = true
            }
            condition.broadcast()
        }
        answer.map(checkAgainIfNeeded)
    }

    // One time for each address. A Mac with no Haven that runs has the address and gives no
    // connection. Without the limit, each answer of that Mac would start a new question.
    private func checkAgainIfNeeded(_ answer: BonjourCall.FoundAddress) {
        guard withoutAConnection.contains(answer.address), checkedAgain.insert(answer.address).inserted else {
            return
        }
        BonjourCall.checkAgain(answer, of: name)
    }
}
