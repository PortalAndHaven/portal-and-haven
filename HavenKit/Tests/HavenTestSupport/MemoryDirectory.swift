import Foundation
import HavenClient
import HavenCore

// Bonjour in memory, for a test. A test must not depend on the network or on a permission of
// macOS. A service that one side registers shows up in each search of its type, with the
// address that the test chose.
//
// Each answer comes later on a queue, as the answers of macOS do. `settle` waits for them.
package final class MemoryDirectory: ServiceDirectory, @unchecked Sendable {
    package struct Service: Equatable, Sendable {
        package let type: String
        package let name: String
        package let port: UInt16
    }

    private final class Handle: ServiceHandle, @unchecked Sendable {
        private let onCancel: @Sendable () -> Void

        init(onCancel: @escaping @Sendable () -> Void) {
            self.onCancel = onCancel
        }

        func cancel() {
            onCancel()
        }
    }

    private let queue = DispatchQueue(label: "haven.test.directory")
    private let lock = NSLock()
    private var services: [Int: Service] = [:]
    private var searches: [Int: (type: String, onEvent: @Sendable (SearchEvent) -> Void)] = [:]
    private var lastNumber = 0
    private var answer = ServiceAnswer.registered
    private var searchAnswer: SearchEvent?
    private var shownToEachSearch: [(type: String, haven: FoundHaven, service: String)] = []
    private var address: NetworkAddress

    package init(address: NetworkAddress = NetworkAddress("192.168.1.20")!) {
        self.address = address
    }

    // What macOS says to the next service.
    package func answerEachService(with answer: ServiceAnswer) {
        lock.withLock { self.answer = answer }
    }

    // What each new search gets first, for example the refusal of macOS.
    package func startEachSearch(with event: SearchEvent?) {
        lock.withLock { searchAnswer = event }
    }

    // Gives these Havens to each new search of this type at its start. A test then does not
    // have to wait for the start of the search, which takes long on a busy machine. With a name of a
    // service, they are the addresses of one Mac. Without it, each one is a Mac of its own.
    package func showToEachSearch(_ havens: [FoundHaven], type: String, service: String? = nil) {
        lock.withLock { shownToEachSearch += havens.map { (type, $0, service ?? Self.service(of: $0)) } }
    }

    private static func service(of haven: FoundHaven) -> String {
        "\(haven.address):\(haven.port)"
    }

    package var registered: [Service] {
        lock.withLock { services.sorted { $0.key < $1.key }.map(\.value) }
    }

    package var runningSearches: Int {
        lock.withLock { searches.count }
    }

    // Gives one Haven to each search of this type, as a Bonjour answer of a different program
    // on the network does.
    package func show(_ haven: FoundHaven, type: String) {
        let listeners = lock.withLock { searches.values.filter { $0.type == type }.map(\.onEvent) }
        queue.async {
            for listener in listeners {
                listener(.found(haven, service: Self.service(of: haven)))
            }
        }
    }

    // Waits until each answer of before this call arrived.
    package func settle() {
        queue.sync {}
    }

    package func register(type: String, name: String, port: UInt16, onAnswer: @escaping @Sendable (ServiceAnswer) -> Void) -> any ServiceHandle {
        let (number, answer, listeners, address) = lock.withLock { () -> (Int, ServiceAnswer, [@Sendable (SearchEvent) -> Void], NetworkAddress) in
            lastNumber += 1
            if self.answer == .registered {
                services[lastNumber] = Service(type: type, name: name, port: port)
            }
            return (lastNumber, self.answer, self.answer == .registered ? searches.values.filter { $0.type == type }.map(\.onEvent) : [], self.address)
        }
        queue.async {
            onAnswer(answer)
            for listener in listeners {
                listener(.found(FoundHaven(address: address, port: port), service: name))
            }
        }
        return Handle { [weak self] in
            self?.lock.withLock { self?.services[number] = nil }
        }
    }

    package func search(type: String, onEvent: @escaping @Sendable (SearchEvent) -> Void) -> any ServiceHandle {
        let (number, first, found) = lock.withLock { () -> (Int, SearchEvent?, [SearchEvent]) in
            lastNumber += 1
            searches[lastNumber] = (type, onEvent)
            let shown = shownToEachSearch.filter { $0.type == type }.map { SearchEvent.found($0.haven, service: $0.service) }
            let registered = services.values.filter { $0.type == type }.map { SearchEvent.found(FoundHaven(address: address, port: $0.port), service: $0.name) }
            return (lastNumber, searchAnswer, shown + registered)
        }
        queue.async {
            if let first {
                onEvent(first)
            }
            for event in found {
                onEvent(event)
            }
        }
        return Handle { [weak self] in
            self?.lock.withLock { self?.searches[number] = nil }
        }
    }
}
