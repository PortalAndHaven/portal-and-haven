import AppKit
import HavenCore
import SwiftUI

@main
struct PortalApp: App {
    @NSApplicationDelegateAdaptor private var delegate: PortalDelegate
    @State private var model = PortalModel()

    var body: some Scene {
        Window(HavenVariant.current.portalName, id: "main") {
            ContentView()
                .environment(model)
                .tint(Palette.accent)
                .frame(minWidth: 800, minHeight: 500)
        }
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Session…") { model.sheet = .newSession(project: nil) }
                    .keyboardShortcut("n")
                    .disabled(!model.isConnected)
                Button("Add Project…") { model.sheet = .addProject }
                    .disabled(!model.isConnected)
            }
        }
    }
}

final class PortalDelegate: NSObject, NSApplicationDelegate {
    // Portal has one window. Without it, the sessions continue in Haven.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
