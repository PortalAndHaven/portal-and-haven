#if os(macOS)
import AppKit
import HavenCore
import Observation
import SwiftUI

// The app of the pair on this Mac that needs an update before Portal can open sessions, see `AppPair`.
// It reads the file of the other app each time, because an update replaces that app while this one runs.
@Observable
final class AppPairOnThisMac {
    static let shared = AppPairOnThisMac()

    private(set) var appThatNeedsAnUpdate: AppPair.App?

    @ObservationIgnored private var launches: NSObjectProtocol?

    private init() {}

    func refresh() {
        let app = found()
        if app != appThatNeedsAnUpdate {
            appThatNeedsAnUpdate = app
        }
    }

    // Haven has no window that looks again by itself. Portal starts again after its update.
    func refreshAtEachStartOfPortal() {
        refresh()
        guard launches == nil else {
            return
        }
        launches = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
        ) { [weak self] change in
            let started = change.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard started?.bundleIdentifier == HavenIdentifiers.portal else {
                return
            }
            MainActor.assumeIsolated {
                self?.refresh()
            }
        }
    }

    var portalKnowsTheUpdateLink: Bool {
        AppPair.portalKnowsTheUpdateLink(Self.info(of: HavenIdentifiers.portal))
    }

    private func found() -> AppPair.App? {
        #if DEBUG
        // `--app-needs-update haven` or `portal`, for a check of the look.
        if let place = CommandLine.arguments.firstIndex(of: "--app-needs-update"), CommandLine.arguments.indices.contains(place + 1) {
            return CommandLine.arguments[place + 1] == "haven" ? .haven : .portal
        }
        #endif
        return AppPair.appThatNeedsAnUpdate(haven: Self.info(of: HavenIdentifiers.haven), portal: Self.info(of: HavenIdentifiers.portal))
    }

    // A `Bundle` keeps the first content that it read, so this reads the file itself.
    private static func info(of identifier: String) -> [String: Any] {
        if Bundle.main.bundleIdentifier == identifier {
            return Bundle.main.infoDictionary ?? [:]
        }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).first?.bundleURL
        guard let app = running ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) else {
            return [:]
        }
        return NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist")) as? [String: Any] ?? [:]
    }
}

extension View {
    // Looks which app needs an update for as long as Portal has no connection to Haven on this Mac.
    func looksForAnOlderApp(while isOffline: Bool) -> some View {
        task(id: isOffline) {
            while isOffline, !Task.isCancelled {
                AppPairOnThisMac.shared.refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}
#endif
