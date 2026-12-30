import Darwin
import Foundation
import Testing
@testable import HavenClient
@testable import HavenCore

struct TimedAnswerTests {
    @Test func aCompleteAnswerArrivesInParts() throws {
        let (here, there) = try UnixSocket.pair()
        defer { [here, there].forEach(Descriptor.close) }
        try Descriptor.writeAll(there, [1, 2, 3, 4, 5])
        let answer = TimedAnswer(from: here)

        #expect(try answer.read(2) == [1, 2])
        #expect(try answer.read(3) == [3, 4, 5])
    }

    @Test func aSlowAnswerEndsAtItsTimeAlsoWhenEachPartIsInTime() throws {
        let (here, there) = try UnixSocket.pair()
        let writer = DispatchGroup()
        defer { [here, there].forEach(Descriptor.close) }
        defer { writer.wait() }
        DispatchQueue.global().async(group: writer) {
            for _ in 0..<16 {
                try? Descriptor.writeAll(there, [0])
                usleep(50000)
            }
        }
        let start = ContinuousClock.now

        #expect(throws: TimedAnswer.Failure.noAnswerInTime) {
            try TimedAnswer(from: here, within: .milliseconds(400)).read(1000)
        }

        #expect(start.duration(to: .now) < .seconds(5))
    }

    @Test func aMachineThatClosesTheConnectionIsNoSlowAnswer() throws {
        let (here, there) = try UnixSocket.pair()
        defer { Descriptor.close(here) }
        Descriptor.close(there)

        #expect(throws: TimedAnswer.Failure.closed) {
            try TimedAnswer(from: here).read(1)
        }
    }
}
