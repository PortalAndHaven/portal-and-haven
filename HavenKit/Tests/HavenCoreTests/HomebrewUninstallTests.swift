import Foundation
import Testing
@testable import HavenCore

@MainActor
struct HomebrewUninstallTests {
    private nonisolated static let ruby = ["/opt/homebrew/Library/Homebrew/vendor/portable-ruby/current/bin/ruby", "-W1", "--disable=gems,rubyopt", "/opt/homebrew/Library/Homebrew/brew.rb"]
    private nonisolated static let removal = ruby + ["uninstall", "--cask", "haven-app"]

    // Stands in for the Haven app and for this Mac.
    @MainActor
    private final class FakeMac {
        var sessions = 0
        var appQuits = true
        var problemWithTheItems: String?
        var toolsThatKeepThePlugin: [String] = []
        var problemWithTheCommand: String?
        private(set) var done: [String] = []
        private(set) var told: [String] = []

        func run(brew: [String]? = HomebrewUninstallTests.removal) async -> Int32 {
            let steps = HomebrewUninstall.Steps(
                quitTheApp: { self.done.append("app"); return self.appQuits },
                removeTheBackgroundItems: { self.done.append("items"); return self.problemWithTheItems },
                removeThePlugins: { self.done.append("plugins"); return self.toolsThatKeepThePlugin },
                removeTheCommand: { self.done.append("command"); return self.problemWithTheCommand },
                forgetTheFirstRun: { self.done.append("first run") }
            )
            return await HomebrewUninstall(brew: brew, countSessions: { self.sessions }, steps: steps, tell: { self.told.append($0) }).run()
        }
    }

    @Test(arguments: [["uninstall", "--cask", "haven-app"], ["rm", "haven-app"], ["remove", "haven-app"], ["--verbose", "uninstall", "haven-app"], ["uninstall", "--zap", "--force", "haven-app"], ["untap", "--force", "portalandhaven/tap"]])
    nonisolated func aRemovalInHomebrewCounts(command: [String]) {
        #expect(HomebrewUninstall.removesTheApp(brew: Self.ruby + command))
    }

    @Test(arguments: [["upgrade"], ["upgrade", "--cask", "haven-app"], ["reinstall", "--cask", "haven-app"], ["install", "--cask", "uninstall"], ["bundle"], []])
    nonisolated func aDifferentCommandOfHomebrewIsNoRemoval(command: [String]) {
        #expect(!HomebrewUninstall.removesTheApp(brew: Self.ruby + command))
    }

    @Test(arguments: [nil, [], ["/bin/zsh", "-c", "Haven homebrew-uninstall uninstall"]] as [[String]?])
    nonisolated func aParentThatIsNotHomebrewIsNoRemoval(parent: [String]?) {
        #expect(!HomebrewUninstall.removesTheApp(brew: parent))
    }

    @Test(arguments: [["upgrade"], ["reinstall", "--cask", "haven-app"]])
    func anUpgradeChangesNothingWhileSessionsRun(command: [String]) async {
        let mac = FakeMac()
        mac.sessions = 2

        let status = await mac.run(brew: Self.ruby + command)

        #expect(status == 0)
        #expect(mac.done.isEmpty)
        #expect(mac.told.isEmpty)
    }

    @Test(arguments: [(1, "1 session still runs. End it"), (3, "3 sessions still run. End them")])
    func aSessionThatRunsStopsTheRemoval(sessions: Int, text: String) async throws {
        let mac = FakeMac()
        mac.sessions = sessions

        let status = await mac.run()

        #expect(status == 1)
        #expect(mac.done.isEmpty)
        #expect(try #require(mac.told.first).contains(text))
    }

    // An open app registers its background items again.
    @Test func theAppClosesBeforeItsItemsGo() async {
        let mac = FakeMac()

        let status = await mac.run()

        #expect(status == 0)
        #expect(mac.done == ["app", "items", "plugins", "command", "first run"])
        #expect(mac.told.isEmpty)
    }

    @Test func anAppThatStaysOpenStopsTheRemoval() async {
        let mac = FakeMac()
        mac.appQuits = false

        let status = await mac.run()

        #expect(status == 1)
        #expect(mac.done == ["app"])
        #expect(mac.told.count == 1)
    }

    @Test func aBackgroundItemThatStaysStopsTheRemoval() async throws {
        let mac = FakeMac()
        mac.problemWithTheItems = "Operation not permitted"

        let status = await mac.run()

        #expect(status == 1)
        #expect(mac.done == ["app", "items"])
        #expect(try #require(mac.told.first).contains("Operation not permitted"))
    }

    @Test func aPluginOrALineThatStaysDoesNotStopTheRemoval() async throws {
        let mac = FakeMac()
        mac.toolsThatKeepThePlugin = ["Test Tool"]
        mac.problemWithTheCommand = "Couldn't change ~/.zshrc."

        let status = await mac.run()

        #expect(status == 0)
        #expect(mac.done.last == "first run")
        #expect(mac.told.count == 2)
        #expect(try #require(mac.told.first).contains("Test Tool"))
        #expect(mac.told.last == "Couldn't change ~/.zshrc.")
    }
}

struct SessionsThatRunTests {
    private let paths = HavenPaths(home: URL(filePath: "/tmp/hv-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory))

    private func remove() {
        try? FileManager.default.removeItem(at: paths.home)
    }

    @Test func aMacWithoutHavenHasNoSessions() {
        #expect(paths.sessionsThatRun().isEmpty)
    }

    // A program that a different test starts at the same moment holds the closed socket until its own start is
    // done. So the end of the session can take a moment.
    @Test(.timeLimit(.minutes(1))) func aSocketIsASessionWhileItListens() async throws {
        defer { remove() }
        try paths.prepare()
        let id = SessionID.random()
        let listener = try UnixSocket.listen(at: paths.socket(for: id))

        #expect(paths.sessionsThatRun() == [id])

        Descriptor.close(listener)
        while !paths.sessionsThatRun().isEmpty {
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    // The process of the tests is no keeper, and no process has the last number.
    @Test(arguments: [getpid(), pid_t.max])
    func theFileOfAKeeperThatIsGoneIsNoSession(process: pid_t) throws {
        defer { remove() }
        try paths.prepare()
        try KeeperMark.write(process, to: paths.socket(for: .random()))

        #expect(paths.sessionsThatRun().isEmpty)
    }

    @Test func theFileOfAKeeperThatRunsIsASession() throws {
        defer { remove() }
        try paths.prepare()
        let program = paths.home.appending(path: "haven-keeper", directoryHint: .notDirectory)
        try FileManager.default.copyItem(at: URL(filePath: "/bin/sleep"), to: program)
        let keeper = Process()
        keeper.executableURL = program
        keeper.arguments = ["60"]
        try keeper.run()
        defer { keeper.terminate() }
        let id = SessionID.random()
        try KeeperMark.write(keeper.processIdentifier, to: paths.socket(for: id))
        try Data().write(to: paths.run.appending(path: "notes.txt"))

        #expect(paths.sessionsThatRun() == [id])
    }
}

struct ProcessArgumentsTests {
    @Test func aProgramGivesItsArgumentsWithTheirSpaces() throws {
        let program = Process()
        program.executableURL = URL(filePath: "/usr/bin/tail")
        program.arguments = ["-f", "/dev/null", "/tmp/one two", ""]
        program.standardError = FileHandle.nullDevice
        try program.run()
        defer { program.terminate() }

        #expect(ProcessArguments.of(program.processIdentifier) == ["/usr/bin/tail", "-f", "/dev/null", "/tmp/one two", ""])
    }

    @Test func aProgramThatIsGoneGivesNoArguments() {
        #expect(ProcessArguments.of(pid_t.max) == nil)
    }

    @Test(arguments: [[], [2, 0, 0], [2, 0, 0, 0]] as [[UInt8]])
    func anAnswerThatIsTooShortGivesNoArguments(bytes: [UInt8]) {
        #expect(ProcessArguments.arguments(in: bytes) == nil)
    }

    @Test func theVariablesAfterTheArgumentsDoNotCount() {
        let bytes: [UInt8] = [2, 0, 0, 0] + Array("/bin/a\0\0\0a\0b c\0HOME=/\0".utf8)

        #expect(ProcessArguments.arguments(in: bytes) == ["a", "b c"])
    }
}
