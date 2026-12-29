import AppKit
import HavenAdapters
import HavenCore

// The steps of `HomebrewUninstall` that only the app can do. macOS gives the background items only to the
// app that registered them.
enum HomebrewRemoval {
    private static let looksAtTheApp = 50
    private static let timeBetweenLooks = Duration.milliseconds(200)

    static var isAsked: Bool {
        CommandLine.arguments.dropFirst().first == HomebrewUninstall.argument
    }

    static func run() -> Never {
        Task {
            let removal = HomebrewUninstall(steps: HomebrewUninstall.Steps(
                quitTheApp: quitTheApp,
                removeTheBackgroundItems: removeTheBackgroundItems,
                removeThePlugins: { await Adapters.standard().turnEachOff().map(\.name) },
                removeTheCommand: removeTheCommand,
                forgetTheFirstRun: HavenModel.forgetTheFirstRun
            ))
            exit(await removal.run())
        }
        dispatchMain()
    }

    private static func quitTheApp() async -> Bool {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: HavenIdentifiers.haven)
            .filter { $0.processIdentifier != getpid() }
        for app in apps {
            app.terminate()
        }
        // macOS renews the state of an NSRunningApplication only in a run loop, and this process has none.
        let processes = apps.map(\.processIdentifier)
        for _ in 0..<looksAtTheApp where processes.contains(where: runs) {
            try? await Task.sleep(for: timeBetweenLooks)
        }
        return !processes.contains(where: runs)
    }

    private static func runs(_ process: pid_t) -> Bool {
        kill(process, 0) == 0
    }

    private static func removeTheBackgroundItems() -> String? {
        for item in [BackgroundService.lidHelper(), .login(), .daemon()] where item.isOn && !item.setOn(false) {
            return item.lastError ?? ""
        }
        return nil
    }

    private static func removeTheCommand() -> String? {
        let command = TerminalCommandSetting()
        guard command.isAdded else {
            return nil
        }
        command.turn(on: false)
        return command.problemText
    }
}
