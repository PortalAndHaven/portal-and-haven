import AppKit
import HavenCore
import HavenCrashReports
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // The crash reports come first, so a crash of the start has a report.
        CrashReports.apply(app: .haven, process: "app", isOn: CrashReports.isOn(for: .haven))
        HavenApp.launchModel.start()
        // The update check starts with the app, also when the settings never open.
        AppUpdater.shared.asksAboutADownloadedUpdate(as: .haven) {
            AppIconImage(size: 56)
        }
    }
}

// The icon of Haven in the menu bar. It has a round mark while an update waits for the user.
//
// It is the only view that is there for as long as the app runs. So it opens the window "Add a
// device" when the haven tool started a pairing, and the settings after a click on a notification.
private struct MenuBarIcon: View {
    @Environment(\.openWindow) private var openWindow
    let model: HavenModel

    var body: some View {
        icon
            .onChange(of: model.pairingsOfTheTool) {
                NSApplication.shared.activate()
                openWindow(id: AddDeviceWindow.id)
            }
            .onChange(of: model.requestsForTheDevicesTab) {
                NSApplication.shared.activate()
                openWindow(id: SettingsWindow.id)
            }
    }

    @ViewBuilder
    private var icon: some View {
        if let update = WaitingUpdateNotice.shared.update ?? AppPairOnThisMac.shared.appThatNeedsAnUpdate.map(AppPair.boxInHaven) {
            Image("MenuBarIconUpdate")
                .accessibilityLabel(update.iconLabel)
        } else {
            Image("MenuBarIcon")
                .accessibilityLabel(HavenVariant.current.havenName)
        }
    }
}

@main
enum HavenStart {
    static func main() {
        guard !HomebrewRemoval.isAsked else {
            HomebrewRemoval.run()
        }
        HavenApp.main()
    }
}

// Haven lives in the menu bar and has no Dock icon. Its windows are the first run and the settings.
struct HavenApp: App {
    // SwiftUI can make the app value more than one time. So there is one model for the launch.
    static let launchModel = HavenModel()

    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = HavenApp.launchModel

    // The window "Add a device" opens only when the user asks for it. A debug launch can open it
    // for a check of the look.
    private static var opensAddDeviceAtLaunch: Bool {
        #if DEBUG
        DebugLaunch.opensAddDevice
        #else
        false
        #endif
    }

    private static var opensSettingsAtLaunch: Bool {
        #if DEBUG
        DebugLaunch.settingsTab != nil
        #else
        false
        #endif
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarPanel()
                .environment(model)
        } label: {
            MenuBarIcon(model: model)
        }
        .menuBarExtraStyle(.window)

        Window("Welcome to \(HavenVariant.current.havenName)", id: FirstRunWindow.id) {
            FirstRunWindow()
                .environment(model)
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .defaultLaunchBehavior(HavenModel.needsFirstRun ? .presented : .suppressed)

        Window("Add a device", id: AddDeviceWindow.id) {
            AddDeviceWindow()
                .environment(model)
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(Self.opensAddDeviceAtLaunch ? .presented : .suppressed)

        // A `Settings` scene of SwiftUI keeps a title bar of macOS over the title bar of the design.
        // So the settings are a normal window. The command keeps Cmd+comma for it.
        Window("\(HavenVariant.current.havenName) Settings", id: SettingsWindow.id) {
            SettingsWindow()
                .environment(model)
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(Self.opensSettingsAtLaunch ? .presented : .suppressed)
        .commands {
            CommandGroup(after: .appInfo) {
                CheckForUpdatesButton()
            }
            CommandGroup(replacing: .appSettings) {
                OpenSettingsButton()
            }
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
