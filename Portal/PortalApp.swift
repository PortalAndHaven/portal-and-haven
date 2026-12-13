import AppKit
import HavenClient
import HavenCore
import HavenWire
import SwiftUI

@main
struct PortalApp: App {
    static let mainWindow = "main"

    @NSApplicationDelegateAdaptor private var delegate: PortalDelegate
    // Portal on the Mac with Haven uses the local socket. It needs no pairing.
    @State private var model = PortalModel(connection: HavenConnection(client: .portal, name: "Portal on this Mac"), route: .standard)

    var body: some Scene {
        Window(HavenVariant.current.portalName, id: Self.mainWindow) {
            ContentView()
                .environment(model)
                .tint(Palette.accent)
                .frame(minWidth: 800, minHeight: 500)
                .onOpenURL { link in
                    model.open(link)
                }
        }
        .defaultSize(width: 1280, height: 800)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                WindowCommand(title: "New Session…") { model.sheet = .newSession(project: nil) }
                    .keyboardShortcut("n")
                    .disabled(!model.isConnected)
                WindowCommand(title: "Add Project…") { model.sheet = .addProject }
                    .disabled(!model.isConnected)
            }
            // Cmd+W works on the chosen session, as it works on a tab in a terminal app. Without a
            // chosen session, it closes the window. Portal can run without its window. Then the
            // key must not end a session that the user does not see.
            CommandGroup(replacing: .saveItem) {
                Button(model.selectedSession == nil ? "Close Window" : "Close Session") {
                    if !Self.mainWindowHasTheKeyboard || !model.closeSelectedSession() {
                        NSApp.keyWindow?.performClose(nil)
                    }
                }
                .keyboardShortcut("w")
                .disabled(model.sheet != nil)
            }
            // The sessions are a list from top to bottom. So the arrow keys go through them, as
            // the keys for the next and the previous tab do in a terminal app.
            CommandGroup(before: .windowArrangement) {
                Button("Show Next Session") { showSession(.next) }
                    .keyboardShortcut(.downArrow)
                Button("Show Previous Session") { showSession(.previous) }
                    .keyboardShortcut(.upArrow)
                Divider()
            }
        }

        MenuBarExtra {
            MenuBarPanel()
                .environment(model)
        } label: {
            MenuBarLabel()
                .environment(model)
        }
        .menuBarExtraStyle(.window)

        #if DEBUG
        Window("Panel", id: DebugLaunch.panelWindowID) {
            MenuBarPanel()
                .environment(model)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(DebugLaunch.showsPanelWindow ? .presented : .suppressed)
        // A link to a session is for the main window. SwiftUI must not open this window for it.
        .handlesExternalEvents(matching: [])
        #endif
    }

    // The panel of the menu bar item can have the keyboard too. It cannot become the main
    // window of the app. The check window of a debug build can, so its id excludes it.
    private static var mainWindowHasTheKeyboard: Bool {
        guard let window = NSApp.keyWindow, window.canBecomeMain else {
            return false
        }
        #if DEBUG
        return window.identifier?.rawValue != DebugLaunch.panelWindowID
        #else
        return true
        #endif
    }

    // While a sheet or a question covers the window, the two keys keep their work in a text
    // field: the end and the start of the text. The check is here and not in a disabled state of
    // the two items. SwiftUI can change that state late, and then the keys do not work.
    private func showSession(_ step: SidebarStep) {
        guard let sheet = NSApp.windows.lazy.compactMap(\.attachedSheet).first else {
            model.showSession(step)
            return
        }
        let move = step == .next
            ? #selector(NSResponder.moveToEndOfDocument(_:))
            : #selector(NSResponder.moveToBeginningOfDocument(_:))
        sheet.firstResponder?.tryToPerform(move, with: nil)
    }
}

// An item of the menu bar that opens a sheet. Portal can run without its window, and a sheet
// needs the window.
private struct WindowCommand: View {
    @Environment(\.openWindow) private var openWindow
    let title: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(title) {
            openWindow(id: PortalApp.mainWindow)
            action()
        }
    }
}

final class PortalDelegate: NSObject, NSApplicationDelegate {
    // Portal stays in the menu bar without its window, so the count of the sessions that need
    // the user stays in view. "Open Portal" of the menu bar item shows the window again.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
