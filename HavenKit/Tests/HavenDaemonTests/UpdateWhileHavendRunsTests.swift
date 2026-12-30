import Darwin
import Foundation
import HavenTestSupport
import Testing
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenKeeper

struct UpdateWhileHavendRunsTests {
    private func program() throws -> URL {
        let file = FileManager.default.temporaryDirectory.appending(path: "havend-\(UUID().uuidString)")
        try FileManager.default.copyItem(at: URL(filePath: TestProducts.daemon), to: file)
        return file
    }

    @Test func aNewProgramCountsWhenTwoLooksFoundIt() throws {
        let file = try program()
        defer { try? FileManager.default.removeItem(at: file) }
        var own = try #require(OwnProgramFile(path: file.path(percentEncoded: false)))

        let before = [own.isReplaced(), own.isReplaced()]
        try FileManager.default.removeItem(at: file)
        let whileItIsGone = [own.isReplaced(), own.isReplaced()]
        try FileManager.default.copyItem(at: URL(filePath: TestProducts.keeper), to: file)
        let after = [own.isReplaced(), own.isReplaced()]

        #expect(before == [false, false])
        #expect(whileItIsGone == [false, false])
        #expect(after == [false, true])
    }

    @Test func aProgramThatIsGoneForAMinuteStops() throws {
        let file = try program()
        defer { try? FileManager.default.removeItem(at: file) }
        var own = try #require(OwnProgramFile(path: file.path(percentEncoded: false)))
        let start = ContinuousClock.now

        let before = own.isGone(now: start)
        try FileManager.default.removeItem(at: file)
        let duringAnUpdate = [own.isGone(now: start + .seconds(5)), own.isGone(now: start + .seconds(60))]
        try Data("text".utf8).write(to: file)
        let whenItIsBack = own.isGone(now: start + .seconds(70))
        try FileManager.default.removeItem(at: file)
        let later = [own.isGone(now: start + .seconds(80)), own.isGone(now: start + .seconds(140))]

        #expect(!before)
        #expect(duringAnUpdate == [false, false])
        #expect(!whenItIsBack)
        #expect(later == [false, true])
    }

    @Test func aFileThatIsNoProgramDoesNotStopHavend() throws {
        let file = try program()
        defer { try? FileManager.default.removeItem(at: file) }
        var own = try #require(OwnProgramFile(path: file.path(percentEncoded: false)))

        try FileManager.default.removeItem(at: file)
        try Data("text".utf8).write(to: file)

        #expect([own.isReplaced(), own.isReplaced()] == [false, false])
    }

    // The other end of the socket is this test. `ended` gets the processes that a keeper would stop.
    private func stops(of names: [String?]) throws -> (results: [Bool], ended: [pid_t]) {
        let (first, second) = try UnixSocket.pair()
        defer {
            Descriptor.close(first)
            Descriptor.close(second)
        }
        var older = OlderHavend()
        var ended: [pid_t] = []
        let results = names.map { name in
            older.stop(at: first, nameOf: { _ in name }, end: { ended.append($0); return true })
        }
        return (results, ended)
    }

    @Test func aSessionStopsOnlyOneRefusedHavend() throws {
        let stops = try stops(of: ["havend", "havend"])

        #expect(stops.results == [true, false])
        #expect(stops.ended == [getpid()])
    }

    @Test func aSessionStopsNoOtherRefusedProgram() throws {
        let stops = try stops(of: ["haven", nil, "Portal"])

        #expect(stops.results == [false, false, false])
        #expect(stops.ended.isEmpty)
    }
}
