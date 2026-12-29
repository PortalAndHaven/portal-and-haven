#if os(macOS)
import Darwin
import Foundation

// The recipe of Haven in the Homebrew tap runs the program of the app with this argument, before Homebrew
// removes the app. Homebrew alone would leave the background items of Haven in macOS, the plugin in the AI
// tools and the lines in the shell files.
//
// Homebrew also runs it at an upgrade and at a reinstall, and it does not tell which command runs. So the
// arguments of the brew process decide. With an unknown command, nothing goes away.
//
// Only the app can do most of the steps, and a test must never do them on the Mac that it runs on. So the
// app gives each step.
@MainActor
public struct HomebrewUninstall {
    public static let argument = "homebrew-uninstall"
    private nonisolated static let removals: Set = ["uninstall", "remove", "rm", "untap"]

    public struct Steps {
        // Closes the Haven app that runs, because it would register the background items again. False when
        // it did not close.
        let quitTheApp: () async -> Bool
        // Gives the reason when macOS still has one of the items.
        let removeTheBackgroundItems: () async -> String?
        // Gives the names of the AI tools that still have the plugin.
        let removeThePlugins: () async -> [String]
        // Gives the warning about a shell file that did not change.
        let removeTheCommand: () -> String?
        // The next install starts with the first run, because the user must turn on each removed part again.
        let forgetTheFirstRun: () -> Void

        public init(
            quitTheApp: @escaping () async -> Bool,
            removeTheBackgroundItems: @escaping () async -> String?,
            removeThePlugins: @escaping () async -> [String],
            removeTheCommand: @escaping () -> String?,
            forgetTheFirstRun: @escaping () -> Void
        ) {
            self.quitTheApp = quitTheApp
            self.removeTheBackgroundItems = removeTheBackgroundItems
            self.removeThePlugins = removeThePlugins
            self.removeTheCommand = removeTheCommand
            self.forgetTheFirstRun = forgetTheFirstRun
        }
    }

    private let brew: [String]?
    private let countSessions: () -> Int
    private let steps: Steps
    private let tell: (String) -> Void

    // Homebrew starts the command itself, so the parent of this process is brew.
    public init(steps: Steps) {
        self.init(
            brew: ProcessArguments.of(getppid()),
            countSessions: { HavenPaths.standard().sessionsThatRun().count },
            steps: steps,
            tell: { FileHandle.standardError.write(Data("\($0)\n".utf8)) }
        )
    }

    init(brew: [String]?, countSessions: @escaping () -> Int, steps: Steps, tell: @escaping (String) -> Void) {
        self.brew = brew
        self.countSessions = countSessions
        self.steps = steps
        self.tell = tell
    }

    // The status for Homebrew. It keeps the app after each status that is not 0. A plugin or a line in a
    // shell file that stays behind does no harm, so that does not stop the removal.
    public func run() async -> Int32 {
        guard Self.removesTheApp(brew: brew) else {
            return 0
        }
        let app = HavenVariant.current.havenName
        let sessions = countSessions()
        guard sessions == 0 else {
            let (stillRun, them) = sessions == 1 ? ("1 session still runs", "it") : ("\(sessions) sessions still run", "them")
            return keepTheApp("\(app) stays on this Mac, because \(stillRun). End \(them) in Portal first. Then run the same command again, in a terminal app other than Portal.")
        }
        guard await steps.quitTheApp() else {
            return keepTheApp("\(app) stays on this Mac, because it's still open. Quit \(app) in the menu bar. Then run the same command again.")
        }
        if let reason = await steps.removeTheBackgroundItems() {
            return keepTheApp("\(app) stays on this Mac, because macOS didn't remove its background items: \(reason)\nRun the same command again.")
        }

        for tool in await steps.removeThePlugins() {
            tell("The plugin of \(app) couldn't be removed from \(tool). You can remove it in \(tool) itself.")
        }
        if let warning = steps.removeTheCommand() {
            tell(warning)
        }
        steps.forgetTheFirstRun()
        return 0
    }

    // The arguments are those of Ruby: its options, the file brew.rb and then the command of the user.
    nonisolated static func removesTheApp(brew: [String]?) -> Bool {
        guard let brew, let file = brew.firstIndex(where: { $0.hasSuffix("/brew.rb") }) else {
            return false
        }
        return brew[(file + 1)...].first { !$0.hasPrefix("-") }.map(removals.contains) ?? false
    }

    private func keepTheApp(_ reason: String) -> Int32 {
        tell(reason)
        return 1
    }
}

extension HavenPaths {
    // Each keeper that runs has a file in the run folder, and havend writes that file again when it is gone.
    // So this needs no havend. A keeper that gives no clear answer counts, because its session can run.
    func sessionsThatRun() -> [SessionID] {
        let files = (try? FileManager.default.contentsOfDirectory(at: run, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { file in
            sessionID(ofSocket: file).flatMap { hasAKeeper(at: file) ? $0 : nil }
        }
    }

    private func hasAKeeper(at file: URL) -> Bool {
        let mark = KeeperMark(at: file)
        guard mark == .socket else {
            return mark.canHaveAKeeper()
        }
        do {
            Descriptor.close(try UnixSocket.connect(to: file))
            return true
        } catch let error as SystemError {
            return error.code != ECONNREFUSED && error.code != ENOENT
        } catch {
            return true
        }
    }
}
#endif
