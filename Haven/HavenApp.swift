import AppKit
import HavenCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        HavenApp.launchModel.start()
    }
}

// Haven lives in the menu bar and has no Dock icon. Its windows are the first run and the settings.
@main
struct HavenApp: App {
    // SwiftUI can make the app value more than one time. So there is one model for the launch.
    static let launchModel = HavenModel()

    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = HavenApp.launchModel

    var body: some Scene {
        MenuBarExtra {
            MenuBarPanel()
                .environment(model)
        } label: {
            Image("MenuBarIcon")
                .accessibilityLabel(HavenVariant.current.havenName)
        }
        .menuBarExtraStyle(.window)

        Window("Welcome to \(HavenVariant.current.havenName)", id: FirstRunWindow.id) {
            FirstRunWindow()
                .environment(model)
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .defaultLaunchBehavior(HavenModel.needsFirstRun ? .presented : .suppressed)

        Settings {
            SettingsWindow()
                .environment(model)
        }

        #if DEBUG
        Window("Panel", id: DebugLaunch.panelWindowID) {
            MenuBarPanel()
                .environment(model)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(DebugLaunch.showsPanelWindow ? .presented : .suppressed)
        #endif
    }
}
