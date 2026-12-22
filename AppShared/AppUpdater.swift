#if os(macOS)
import Combine
import Foundation
import HavenCore
import Observation
import Sparkle
import SwiftUI

// The update check of the Haven app and of Portal for the Mac. The updates come from the releases
// of the public repository, see "Updates" in `docs/haven-design.md`. Sparkle keeps its settings in
// the defaults of the app, and this class writes a setting only when the user changes it.
//
// A debug build has no update check, because a release must not replace a build of the source. An
// app with no public key of the updates has none too. In such an app Sparkle does not start.
@Observable
final class AppUpdater {
    static let shared = AppUpdater()

    // Why this app has no update check. Nil in a release with the public key of the updates. A
    // view can read it before Sparkle starts.
    static let obstacle = AppUpdates.obstacle(isDebugBuild: isDebugBuild, info: Bundle.main.infoDictionary ?? [:])

    #if DEBUG
    private static let isDebugBuild = true
    #else
    private static let isDebugBuild = false
    #endif

    // "Haven 1.0.0", for the tab "Updates".
    let versionText: String

    // False while Sparkle works on a check or on an update.
    private(set) var canCheck = false

    var checksAutomatically: Bool {
        didSet {
            if let updater = controller?.updater, updater.automaticallyChecksForUpdates != checksAutomatically {
                updater.automaticallyChecksForUpdates = checksAutomatically
            }
        }
    }

    // With this on, Sparkle downloads an update with no window, and the app then asks the question
    // "Update ready". It is the same setting as the checkbox "Download and install updates
    // automatically from now on" in the update window of Sparkle. Sparkle has no way to hide that
    // checkbox, so this value follows it.
    var installsAutomatically: Bool {
        didSet {
            if let updater = controller?.updater, updater.automaticallyDownloadsUpdates != installsAutomatically {
                updater.automaticallyDownloadsUpdates = installsAutomatically
            }
        }
    }

    // True when the switch "Check for updates automatically" changes something.
    var takesAChange: Bool {
        controller != nil || showsASample
    }

    // True when the switch "Install updates automatically" changes something.
    var canInstallAutomatically: Bool {
        takesAChange && AppUpdates.canInstallAutomatically(checksAutomatically: checksAutomatically, info: info)
    }

    private let info: [String: Any]
    private let appName: String
    // Sparkle does not keep its two delegates, so this class keeps them.
    private let question = UpdateReadyQuestion()
    private let reminder: WaitingUpdateReminder
    private let controller: SPUStandardUpdaterController?
    private var observers: Set<AnyCancellable> = []
    private let showsASample: Bool

    private init() {
        let info = Bundle.main.infoDictionary ?? [:]
        self.info = info
        let appName = info["CFBundleDisplayName"] as? String ?? ProcessInfo.processInfo.processName
        self.appName = appName
        let reminder = WaitingUpdateReminder(appName: appName)
        self.reminder = reminder

        #if DEBUG
        // `--sample-updates` shows the tab "Updates" as a release shows it, for a check of the
        // look. The button "Check now" then does nothing.
        showsASample = CommandLine.arguments.contains("--sample-updates")
        #else
        showsASample = false
        #endif

        versionText = AppUpdates.versionText(appName: appName, info: info)

        guard Self.obstacle == nil else {
            controller = nil
            checksAutomatically = AppUpdates.checksAutomaticallyAtFirst(info: info)
            installsAutomatically = AppUpdates.installsAutomaticallyAtFirst(info: info)
            canCheck = showsASample
            return
        }

        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: question, userDriverDelegate: reminder)
        self.controller = controller
        checksAutomatically = controller.updater.automaticallyChecksForUpdates
        installsAutomatically = controller.updater.automaticallyDownloadsUpdates

        controller.updater.publisher(for: \.canCheckForUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] canCheck in
                self?.canCheck = canCheck
            }
            .store(in: &observers)

        // The update window of Sparkle can change the two settings too.
        controller.updater.publisher(for: \.automaticallyChecksForUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] checks in
                if self?.checksAutomatically != checks {
                    self?.checksAutomatically = checks
                }
            }
            .store(in: &observers)

        controller.updater.publisher(for: \.automaticallyDownloadsUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] installs in
                if self?.installsAutomatically != installs {
                    self?.installsAutomatically = installs
                }
            }
            .store(in: &observers)
    }

    // While an update waits for the user, a check brings the update window of Sparkle to the front.
    func check() {
        controller?.checkForUpdates(nil)
    }

    // Gives the question "Update ready" what it needs from its app: which app asks, and its icon.
    // The app calls this at its start, so the update check also starts when the settings never
    // open.
    func asksAboutADownloadedUpdate<IconView: View>(as app: AppUpdates.UpdatedApp, @ViewBuilder icon: @escaping () -> IconView) {
        question.host = UpdateReadyQuestion.Host(app: app, appName: appName) { AnyView(icon()) }

        #if DEBUG
        // `--update-ready <version>` shows the question with this version, for a check of the
        // look. "Restart and install" then only closes the question.
        if let place = CommandLine.arguments.firstIndex(of: "--update-ready"), CommandLine.arguments.indices.contains(place + 1) {
            let version = CommandLine.arguments[place + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [question] in
                question.preview(version: version)
            }
        }
        // `--update-available <version>` shows this version as an update that waits, one second
        // after the start, for a check of the look. The button "Update…" then opens no window.
        if let place = CommandLine.arguments.firstIndex(of: "--update-available"), CommandLine.arguments.indices.contains(place + 1) {
            let update = AppUpdates.waitingUpdate(appName: appName, version: CommandLine.arguments[place + 1])
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                WaitingUpdateNotice.shared.update = update
            }
        }
        #endif
    }
}

// The item below "About" in the app menu of the two Mac apps. It does the same as "Check now" in the
// tab "Updates". SwiftUI makes the menu before the app delegate starts Sparkle. So the item reads
// nothing of `AppUpdater.shared`, which would start Sparkle too early. During a check, Sparkle
// brings the window of that check to the front.
struct CheckForUpdatesButton: View {
    var body: some View {
        Button("Check for Updates…") {
            AppUpdater.shared.check()
        }
        .disabled(AppUpdater.obstacle != nil)
    }
}

// The update that waits for the user, for the menu bar icon and the menu bar panel of an app with
// no Dock icon. It is no part of `AppUpdater`: a view that reads it must not start Sparkle. The
// app delegate starts Sparkle, after the crash reports.
@Observable
final class WaitingUpdateNotice {
    static let shared = WaitingUpdateNotice()

    // The texts of the box about the update. Nil when no update waits, and in an app that leaves
    // each update to the window of Sparkle.
    fileprivate(set) var update: AppUpdates.WaitingUpdate?
}

// Sparkle asks this object how it shows an update that it found. The answers are for an app with
// no Dock icon, see `AppUpdates.showsAWaitingUpdateItself`. An app with a Dock icon gets the
// standard answers of Sparkle.
private final class WaitingUpdateReminder: NSObject, SPUStandardUserDriverDelegate {
    private let appName: String

    init(appName: String) {
        self.appName = appName
    }

    // Sparkle uses the same test for an app in the background.
    private var hasDockIcon: Bool {
        NSApplication.shared.activationPolicy() != .accessory
    }

    var supportsGentleScheduledUpdateReminders: Bool {
        AppUpdates.showsAWaitingUpdateItself(hasDockIcon: hasDockIcon)
    }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        AppUpdates.sparkleOpensItsWindowByItself(hasDockIcon: hasDockIcon, theWindowComesInFront: immediateFocus)
    }

    // Sparkle calls this for each update that it found, with its own window or without it. The
    // window can go behind other windows after the user saw it, so the app shows the update for
    // as long as it waits.
    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        guard AppUpdates.showsAWaitingUpdateItself(hasDockIcon: hasDockIcon) else {
            return
        }
        WaitingUpdateNotice.shared.update = AppUpdates.waitingUpdate(appName: appName, version: update.displayVersionString)
    }

    // The user installed the update, skipped it or asked for it later, or the update failed.
    func standardUserDriverWillFinishUpdateSession() {
        WaitingUpdateNotice.shared.update = nil
    }
}
#endif
