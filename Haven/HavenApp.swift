import AppKit
import HavenCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    let service = BackgroundService()

    func applicationDidFinishLaunching(_ notification: Notification) {
        service.registerIfNeeded()

        // The user can change the approval in System Settings while Haven runs. So each time
        // the menu opens, it reads the state again.
        NotificationCenter.default.addObserver(self, selector: #selector(menuDidOpen), name: NSMenu.didBeginTrackingNotification, object: nil)
    }

    @objc private func menuDidOpen() {
        service.refresh()
    }
}

@main
struct HavenApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra(HavenVariant.current.havenName, systemImage: "sailboat") {
            HavenMenu(service: appDelegate.service)
        }
    }
}

private struct HavenMenu: View {
    let service: BackgroundService

    var body: some View {
        Text(HavenVariant.current.havenName)
        Text(service.summary)

        if service.needsApproval {
            Button("Open Login Items…") {
                service.openLoginItemsSettings()
            }
        }

        Divider()

        Button("Quit") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}
