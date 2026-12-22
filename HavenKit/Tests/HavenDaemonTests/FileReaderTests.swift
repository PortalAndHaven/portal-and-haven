import Darwin
import Dispatch
import Foundation
import Testing
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenWire

// The threads of the reads. A read here waits as a read of a slow disk does.
struct FileReaderTests {
    private final class Client {}

    private let clock = ContinuousClock()

    private func answers(_ reader: FileReader, _ count: Int, seconds: Int32 = 10) -> [FileReader.Answer] {
        var answers: [FileReader.Answer] = []
        let end = clock.now + .seconds(Int(seconds))
        while answers.count < count, clock.now < end {
            Descriptor.waitUntilReadable(reader.descriptor, milliseconds: 100)
            answers += reader.answers(now: clock.now)
        }
        return answers
    }

    private func reason(_ answer: FileReader.Answer?) throws -> String? {
        var decoder = LinkDecoder()
        decoder.append(answer?.frame ?? [])
        guard case .failed(let failure) = try decoder.next() else {
            return nil
        }
        return failure.reason
    }

    @Test func aReadThatIsDoneWakesTheLoop() throws {
        let reader = try FileReader()
        let client = Client()

        try reader.start(for: ObjectIdentifier(client), request: 1, now: clock.now) { [1, 2, 3] }
        let woke = Descriptor.waitUntilReadable(reader.descriptor, milliseconds: 10_000)
        let answer = reader.answers(now: clock.now)

        #expect(woke)
        #expect(answer.map(\.frame) == [[1, 2, 3]])
        #expect(answer.first?.client == ObjectIdentifier(client))
        #expect(!Descriptor.waitUntilReadable(reader.descriptor, milliseconds: 0))
        #expect(reader.nextDeadline == nil)
    }

    @Test func aSlowReadDoesNotStopADifferentRead() throws {
        let reader = try FileReader()
        let client = Client()
        let slow = DispatchSemaphore(value: 0)
        defer { slow.signal() }

        try reader.start(for: ObjectIdentifier(client), request: 1, now: clock.now) { slow.wait(); return [1] }
        try reader.start(for: ObjectIdentifier(client), request: 2, now: clock.now) { [2] }

        #expect(answers(reader, 1).map(\.frame) == [[2]])
    }

    @Test func aReadThatTakesTooLongGivesAnAnswerOneTime() throws {
        let reader = try FileReader(limits: .init(time: .seconds(60)))
        let client = Client()
        let slow = DispatchSemaphore(value: 0)
        let start = clock.now

        try reader.start(for: ObjectIdentifier(client), request: 1, now: start) { slow.wait(); return [1] }
        let before = reader.answers(now: start + .seconds(59))
        let deadline = reader.nextDeadline
        let late = reader.answers(now: start + .seconds(60))
        slow.signal()
        Descriptor.waitUntilReadable(reader.descriptor, milliseconds: 10_000)

        #expect(before.isEmpty)
        #expect(deadline == start + .seconds(60))
        #expect(try reason(late.first) == "This file takes too long to open. Try again in a moment.")
        #expect(reader.answers(now: clock.now).isEmpty)
    }

    @Test func aClientThatIsGoneGetsNoAnswer() throws {
        let reader = try FileReader()
        let gone = Client()
        let stays = Client()
        let slow = DispatchSemaphore(value: 0)

        try reader.start(for: ObjectIdentifier(gone), request: 1, now: clock.now) { slow.wait(); return [1] }
        reader.forget(ObjectIdentifier(gone))
        slow.signal()
        try reader.start(for: ObjectIdentifier(stays), request: 2, now: clock.now) { usleep(50_000); return [2] }

        #expect(answers(reader, 2, seconds: 1).map(\.frame) == [[2]])
    }

    @Test func oneClientCannotTakeEachRead() throws {
        let reader = try FileReader(limits: .init(ofOneClient: 2, ofHaven: 3))
        let clients = [Client(), Client()]
        let slow = DispatchSemaphore(value: 0)
        func start(_ client: Client) throws {
            try reader.start(for: ObjectIdentifier(client), request: 1, now: clock.now) { slow.wait(); return [1] }
        }

        try start(clients[0])
        try start(clients[0])
        #expect(throws: FileReadError.tooManyAtTheSameTime) { try start(clients[0]) }
        try start(clients[1])
        reader.forget(ObjectIdentifier(clients[0]))
        // The reads of the client that is gone still run.
        #expect(throws: FileReadError.tooManyAtTheSameTime) { try start(clients[1]) }
        for _ in 0..<3 {
            slow.signal()
        }

        #expect(answers(reader, 1).count == 1)
        while Descriptor.waitUntilReadable(reader.descriptor, milliseconds: 200) {
            _ = reader.answers(now: clock.now)
        }
        try start(clients[1])
        slow.signal()
        #expect(answers(reader, 1).count == 1)
    }
}
