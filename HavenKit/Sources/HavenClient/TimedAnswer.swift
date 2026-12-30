import Foundation
import HavenCore

// Reads the answer of a machine on the network. The complete answer has one end time. With a time for
// each part, a machine that sends one byte every few seconds could keep Portal waiting for minutes.
struct TimedAnswer {
    static let time = Duration.seconds(5)

    enum Failure: Error, Equatable {
        case noAnswerInTime
        case closed
        case broken
    }

    private let descriptor: Int32
    private let end: ContinuousClock.Instant

    init(from descriptor: Int32, within time: Duration = Self.time) {
        self.descriptor = descriptor
        end = .now + time
    }

    func read(_ count: Int) throws(Failure) -> [UInt8] {
        var result: [UInt8] = []
        while result.count < count {
            let left = Int32(clamping: Int((end - .now) / .milliseconds(1)))
            guard left > 0, Descriptor.waitUntilReadable(descriptor, milliseconds: left) else {
                throw .noAnswerInTime
            }
            var rest = [UInt8](repeating: 0, count: count - result.count)
            switch Descriptor.read(descriptor, into: &rest) {
            case .bytes(let read):
                result += rest[..<read]
            case .wouldBlock:
                continue
            case .closed:
                throw .closed
            case .failed:
                throw .broken
            }
        }
        return result
    }
}
