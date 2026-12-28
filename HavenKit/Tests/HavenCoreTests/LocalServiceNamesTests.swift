import Darwin
import Foundation
import Testing
@testable import HavenCore

struct LocalServiceNamesTests {
    private let paths = HavenPaths(home: URL(filePath: "/tmp/hv-names", directoryHint: .isDirectory))
    private let id = SessionID("abcd2345")!

    @Test func eachDoorHasANameThatGivesTheSameDoor() {
        for door in [LocalDoor.daemon, .portal, .session(id)] {
            #expect(LocalDoor(name: door.name) == door)
        }
    }

    @Test(arguments: ["", "session", "session ", "session abc", "session ../../x", "Daemon"])
    func aTextThatIsNoDoorGivesNoDoor(text: String) {
        #expect(LocalDoor(name: text) == nil)
    }

    @Test func thePathOfASocketGivesItsDoor() {
        #expect(LocalDoor(socket: paths.daemonSocket, of: paths) == .daemon)
        #expect(LocalDoor(socket: paths.portalSocket, of: paths) == .portal)
        #expect(LocalDoor(socket: paths.socket(for: id), of: paths) == .session(id))
    }

    @Test func theSocketOfADifferentHomeFolderGivesNoDoor() {
        let other = HavenPaths(home: URL(filePath: "/tmp/hv-other", directoryHint: .isDirectory))

        #expect(LocalDoor(socket: other.daemonSocket, of: paths) == nil)
        #expect(LocalDoor(socket: other.socket(for: id), of: paths) == nil)
    }

    @Test func aHomeFolderOfItsOwnUsesTheSockets() {
        #expect(LocalServiceClient.forHaven(at: paths) == nil)
    }
}

struct KeeperMarkTests {
    private let file = URL(filePath: "/tmp/hv-mark-\(UUID().uuidString)")

    @Test func theFileOfAKeeperHoldsItsProcess() throws {
        defer { unlink(file.path(percentEncoded: false)) }

        try KeeperMark.write(to: file)

        #expect(KeeperMark(at: file) == .process(getpid()))
    }

    @Test func aSocketIsTheFileOfAnOlderKeeper() throws {
        let listener = try UnixSocket.listen(at: file)
        defer {
            Descriptor.close(listener)
            unlink(file.path(percentEncoded: false))
        }

        #expect(KeeperMark(at: file) == .socket)
    }

    @Test func aFileThatIsNotThereIsNoMark() {
        #expect(KeeperMark(at: file) == .none)
    }

    @Test(arguments: ["", "text", "0", "1", "-5"])
    func aFileWithoutAProcessIsUnknown(text: String) throws {
        defer { unlink(file.path(percentEncoded: false)) }
        try Data(text.utf8).write(to: file)

        #expect(KeeperMark(at: file) == .unknown)
    }

    @Test(.timeLimit(.minutes(1))) func aNamedPipeDoesNotBlockTheRead() {
        defer { unlink(file.path(percentEncoded: false)) }
        #expect(mkfifo(file.path(percentEncoded: false), 0o600) == 0)

        #expect(KeeperMark(at: file) == .unknown)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["/dev/zero", "/etc/hosts"])
    func aLinkIsNoFileOfAKeeper(target: String) throws {
        defer { unlink(file.path(percentEncoded: false)) }
        #expect(symlink(target, file.path(percentEncoded: false)) == 0)

        #expect(KeeperMark(at: file) == .unknown)
        #expect(!KeeperMark(at: file).canHaveAKeeper())
    }

    @Test func aKeeperRemovesOnlyItsOwnFile() throws {
        defer { unlink(file.path(percentEncoded: false)) }
        try Data("4321".utf8).write(to: file)

        KeeperMark.remove(at: file)
        #expect(KeeperMark(at: file) == .process(4321))

        try KeeperMark.write(to: file)
        KeeperMark.remove(at: file)
        #expect(KeeperMark(at: file) == .none)
    }

    @Test func aDifferentProgramWithTheSameProcessIdIsNoKeeper() {
        let mark = KeeperMark.process(4321)

        #expect(mark.canHaveAKeeper { _ in "haven-keeper" })
        #expect(!mark.canHaveAKeeper { _ in "zsh" })
        #expect(!mark.canHaveAKeeper { _ in nil })
    }
}
