import Darwin
import Foundation
import Testing
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenWire

struct DiskLookTests {
    private func folder() throws -> String {
        let folder = FileManager.default.temporaryDirectory.appending(path: "disk-look-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return GivenFolder.clean(folder.path(percentEncoded: false))
    }

    // The disk of this test answers only after the test lets it.
    @Test func aDiskThatDoesNotAnswerHoldsNobodyUp() throws {
        let disk = "/Volumes/\(UUID().uuidString)"
        let answers = DispatchSemaphore(value: 0)
        let clock = ContinuousClock()

        let first = DiskLook.answer(for: "\(disk)/shop", longest: .milliseconds(50)) { answers.wait(timeout: .now() + 60) == .success }
        let start = clock.now
        let second = DiskLook.answer(for: "\(disk)/other/folder", longest: .seconds(60)) { true }
        let secondTook = clock.now - start
        let otherDisk = DiskLook.answer(for: "/Volumes/\(UUID().uuidString)") { true }

        #expect(first == nil)
        #expect(second == nil)
        #expect(secondTook < .seconds(30))
        #expect(otherDisk == true)
        #expect(StateError.noFolder(at: "\(disk)/shop") == .diskDoesNotAnswer("\(disk)/shop"))

        answers.signal()
        let deadline = clock.now + .seconds(20)
        while DiskLook.isLate(for: disk), clock.now < deadline {
            usleep(10_000)
        }
        #expect(DiskLook.answer(for: "\(disk)/shop") { true } == true)
        #expect(StateError.noFolder(at: "\(disk)/shop") == .folderNotFound("\(disk)/shop"))
    }

    @Test(arguments: [
        ("/Volumes/Server/shop/app", "Volumes/Server"),
        ("/Users/me/Development/shop/app", "Users/me/Development/shop"),
        ("/tmp", "tmp"),
        ("/", ""),
    ])
    func thePathsOfOneDiskHaveOnePlace(path: String, place: String) {
        #expect(DiskLook.place(of: path) == place)
    }

    @Test func theListHasOnlyTheFoldersThatTheUserSees() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(atPath: folder) }
        for name in ["shop 10", "shop 9", ".git", "Portal.app", "hidden"] {
            try FileManager.default.createDirectory(atPath: "\(folder)/\(name)", withIntermediateDirectories: true)
        }
        try Data().write(to: URL(filePath: "\(folder)/file"))
        try FileManager.default.createSymbolicLink(atPath: "\(folder)/link", withDestinationPath: "\(folder)/shop 9")
        #expect(chflags("\(folder)/hidden", UInt32(UF_HIDDEN)) == 0)

        #expect(GivenFolder.names(in: folder) == ["link", "shop 9", "shop 10"])
        #expect(GivenFolder.names(in: "\(folder)/gone") == nil)
    }

    @Test func aFileOfAConversationIsNoFolder() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(atPath: folder) }
        try Data().write(to: URL(filePath: "\(folder)/file"))

        #expect(GivenFolder.isFile("\(folder)/file"))
        #expect(!GivenFolder.isFile(folder))
        #expect(!GivenFolder.isFile("\(folder)/gone"))
    }

    @Test(arguments: [("/a/./b/../c/", "/a/c"), ("/", "/"), ("/../a//b", "/a/b")])
    func aPathWithNoDiskHasOneFormToo(path: String, clean: String) {
        #expect(GivenFolder.withoutDots(path) == clean)
    }

    // MARK: - The size of the state

    @Test func aLongCommandIsCut() {
        let long = String(repeating: "\u{1}", count: 1_000_000)

        #expect(StoredSession.shortened(["npm", "test", ""]) == ["npm", "test", ""])
        #expect(StoredSession.shortened(["sh", "-c", long]).joined().utf8.count < StoredSession.longestCommand + 10)
        #expect(StoredSession.shortened([String](repeating: "a", count: 1_000_000)).count <= StoredSession.longestCommand)
        #expect(StoredSession.shortened([]) == [])
    }

    @Test func aStateThatIsTooLargeLosesItsOldestEndedSessions() throws {
        func session(_ id: SessionID, endedAt: Double?) -> SessionSummary {
            var stored = StoredSession(id: id, project: UUID(), program: .terminal, command: [String(repeating: "a", count: 1000)], folder: "/", startedAt: .now)
            stored.endedAt = endedAt.map(Date.init(timeIntervalSince1970:))
            return SessionSummary(stored, live: nil)
        }
        let running = session(.random(), endedAt: nil)
        let ended = (1...8).map { session(.random(), endedAt: Double($0)) }
        let state = LinkState(projects: [], sessions: ended + [running])

        let whole = StateFrame(state)
        let small = StateFrame(state, largest: 5000)
        var decoder = LinkDecoder()
        decoder.append(small.bytes)
        let message = try decoder.next()

        #expect(whole.sessionsLeftOut == 0)
        #expect(small.bytes.count <= 5000)
        guard case .state(let sent) = message else {
            Issue.record("There is no state.")
            return
        }
        #expect(sent.sessions.map(\.id) == ended.suffix(8 - small.sessionsLeftOut).map(\.id) + [running.id])
        #expect(small.sessionsLeftOut > 0 && small.sessionsLeftOut < 8)
    }
}
