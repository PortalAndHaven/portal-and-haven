#if os(macOS)
import Combine
import Foundation
import HavenCore
import Observation
import Sparkle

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
            controller?.updater.automaticallyChecksForUpdates = checksAutomatically
        }
    }

    // True when the switch of the tab "Updates" changes something.
    var takesAChange: Bool {
        controller != nil || showsASample
    }

    private let controller: SPUStandardUpdaterController?
    private var observer: AnyCancellable?
    private let showsASample: Bool

    private init() {
        let info = Bundle.main.infoDictionary ?? [:]
        let appName = info["CFBundleDisplayName"] as? String ?? ProcessInfo.processInfo.processName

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
            canCheck = showsASample
            return
        }

        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        self.controller = controller
        checksAutomatically = controller.updater.automaticallyChecksForUpdates

        observer = controller.updater.publisher(for: \.canCheckForUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] canCheck in
                self?.canCheck = canCheck
            }
    }

    func check() {
        controller?.checkForUpdates(nil)
    }
}
#endif
