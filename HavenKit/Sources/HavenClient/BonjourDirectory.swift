import Darwin
import Foundation
import HavenCore
import dnssd

// Bonjour through the dns_sd functions of macOS. A service needs only a port there, and the
// listener of Haven is a plain socket of the background program.
//
// macOS asks the user one time for the local network when an app registers or looks for a
// service. With no permission, each call gives the error "policy denied".
struct BonjourDirectory: ServiceDirectory {
    func register(type: String, name: String, port: UInt16, onAnswer: @escaping @Sendable (ServiceAnswer) -> Void) -> any ServiceHandle {
        BonjourRegistration(type: type, name: name, port: port, onAnswer: onAnswer)
    }

    func search(type: String, onEvent: @escaping @Sendable (SearchEvent) -> Void) -> any ServiceHandle {
        BonjourSearch(type: type, onEvent: onEvent)
    }
}

private func isRefusal(_ error: DNSServiceErrorType) -> Bool {
    Int(error) == kDNSServiceErr_PolicyDenied
}

// One call of dns_sd that runs until `stop`. Each answer comes on the queue of its owner, and
// only that queue uses this object. The call holds a pointer to this object, so the object
// lives until `stop`.
private final class BonjourCall: @unchecked Sendable {
    var reference: DNSServiceRef?
    var onRegistered: ((DNSServiceErrorType) -> Void)?
    var onService: ((DNSServiceFlags, UInt32, DNSServiceErrorType, String, String, String) -> Void)?
    var onResolved: ((DNSServiceErrorType, UInt32, String, UInt16) -> Void)?
    var onAddress: ((DNSServiceErrorType, NetworkAddress?) -> Void)?

    var context: UnsafeMutableRawPointer {
        Unmanaged.passUnretained(self).toOpaque()
    }

    static func from(_ context: UnsafeMutableRawPointer?) -> BonjourCall? {
        context.map { Unmanaged<BonjourCall>.fromOpaque($0).takeUnretainedValue() }
    }

    func stop() {
        if let reference {
            DNSServiceRefDeallocate(reference)
        }
        reference = nil
    }
}

private final class BonjourRegistration: ServiceHandle, @unchecked Sendable {
    private let queue = DispatchQueue(label: "haven.bonjour.registration")
    private let call = BonjourCall()

    init(type: String, name: String, port: UInt16, onAnswer: @escaping @Sendable (ServiceAnswer) -> Void) {
        queue.async { [call, queue] in
            call.onRegistered = { error in
                onAnswer(error == kDNSServiceErr_NoError ? .registered : isRefusal(error) ? .notAllowed : .failed)
            }
            let error = DNSServiceRegister(&call.reference, 0, 0, name, type, nil, nil, port.bigEndian, 0, nil, { _, _, error, _, _, _, context in
                BonjourCall.from(context)?.onRegistered?(error)
            }, call.context)
            guard error == kDNSServiceErr_NoError, let reference = call.reference else {
                onAnswer(isRefusal(error) ? .notAllowed : .failed)
                return
            }
            DNSServiceSetDispatchQueue(reference, queue)
        }
    }

    func cancel() {
        queue.async { [call] in
            call.onRegistered = nil
            call.stop()
        }
    }
}

// Finds each service of one type and gives each IPv4 address of its Mac with the port. That
// takes three calls for each service: the name, then the host and the port, then the address.
private final class BonjourSearch: ServiceHandle, @unchecked Sendable {
    private let queue = DispatchQueue(label: "haven.bonjour.search")
    private let onEvent: @Sendable (SearchEvent) -> Void
    private var calls: [BonjourCall] = []
    private var isCancelled = false

    init(type: String, onEvent: @escaping @Sendable (SearchEvent) -> Void) {
        self.onEvent = onEvent
        queue.async { [self] in
            browse(type)
        }
    }

    func cancel() {
        queue.async { [self] in
            isCancelled = true
            for call in calls {
                call.stop()
            }
            calls.removeAll()
        }
    }

    private func browse(_ type: String) {
        let call = BonjourCall()
        call.onService = { [weak self] flags, interface, error, name, type, domain in
            guard let self, !isCancelled else {
                return
            }
            guard error == kDNSServiceErr_NoError else {
                onEvent(isRefusal(error) ? .notAllowed : .failed)
                return
            }
            if flags & DNSServiceFlags(kDNSServiceFlagsAdd) != 0 {
                resolve(name: name, type: type, domain: domain, interface: interface)
            }
        }
        let error = DNSServiceBrowse(&call.reference, 0, 0, type, nil, { _, flags, interface, error, name, type, domain, context in
            BonjourCall.from(context)?.onService?(flags, interface, error, name.map { String(cString: $0) } ?? "", type.map { String(cString: $0) } ?? "", domain.map { String(cString: $0) } ?? "")
        }, call.context)
        start(call, error)
    }

    private func resolve(name: String, type: String, domain: String, interface: UInt32) {
        let call = BonjourCall()
        call.onResolved = { [weak self] error, interface, host, port in
            guard let self, !isCancelled, error == kDNSServiceErr_NoError else {
                return
            }
            address(of: host, interface: interface, port: port)
        }
        let error = DNSServiceResolve(&call.reference, 0, interface, name, type, domain, { _, _, interface, error, _, host, port, _, _, context in
            BonjourCall.from(context)?.onResolved?(error, interface, host.map { String(cString: $0) } ?? "", UInt16(bigEndian: port))
        }, call.context)
        start(call, error)
    }

    private func address(of host: String, interface: UInt32, port: UInt16) {
        let call = BonjourCall()
        call.onAddress = { [weak self] error, address in
            guard let self, !isCancelled, error == kDNSServiceErr_NoError, let address else {
                return
            }
            onEvent(.found(FoundHaven(address: address, port: port)))
        }
        let error = DNSServiceGetAddrInfo(&call.reference, 0, interface, DNSServiceProtocol(kDNSServiceProtocol_IPv4), host, { _, _, _, error, _, address, _, context in
            var found: NetworkAddress?
            if let address, address.pointee.sa_family == sa_family_t(AF_INET) {
                found = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                    NetworkAddress(value: UInt32(bigEndian: $0.pointee.sin_addr.s_addr))
                }
            }
            BonjourCall.from(context)?.onAddress?(error, found)
        }, call.context)
        start(call, error)
    }

    // Only the first call can tell that macOS refuses the local network. A later call that does
    // not start loses one address, and the search goes on.
    private func start(_ call: BonjourCall, _ error: DNSServiceErrorType) {
        guard error == kDNSServiceErr_NoError, let reference = call.reference else {
            if calls.isEmpty {
                onEvent(isRefusal(error) ? .notAllowed : .failed)
            }
            return
        }
        calls.append(call)
        DNSServiceSetDispatchQueue(reference, queue)
    }
}
