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

    // Why this app has no update check. Nil in a release with the public key of the updates.
    let obstacle: AppUpdates.Obstacle?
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
    private let question = UpdateReadyQuestion()
    private let controller: SPUStandardUpdaterController?
    private var observers: Set<AnyCancellable> = []
    private let showsASample: Bool

    private init() {
        let info = Bundle.main.infoDictionary ?? [:]
        self.info = info
        appName = info["CFBundleDisplayName"] as? String ?? ProcessInfo.processInfo.processName

        #if DEBUG
        let isDebugBuild = true
        // `--sample-updates` shows the tab "Updates" as a release shows it, for a check of the
        // look. The button "Check now" then does nothing.
        showsASample = CommandLine.arguments.contains("--sample-updates")
        #else
        let isDebugBuild = false
        showsASample = false
        #endif

        obstacle = AppUpdates.obstacle(isDebugBuild: isDebugBuild, info: info)
        versionText = AppUpdates.versionText(appName: appName, info: info)

        guard obstacle == nil else {
            controller = nil
            checksAutomatically = AppUpdates.checksAutomaticallyAtFirst(info: info)
            installsAutomatically = AppUpdates.installsAutomaticallyAtFirst(info: info)
            canCheck = showsASample
            return
        }

        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: question, userDriverDelegate: nil)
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
        #endif
    }
}
#endif
