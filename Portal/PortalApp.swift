import AppKit
import HavenClient
import HavenCore
import HavenWire
import SwiftUI

@main
struct PortalApp: App {
    @NSApplicationDelegateAdaptor private var delegate: PortalDelegate
    // Portal on the Mac with Haven uses the local socket. It needs no pairing.
    @State private var model = PortalModel(connection: HavenConnection(client: .portal, name: "Portal on this Mac"), route: .standard)

    var body: some Scene {
        Window(HavenVariant.current.portalName, id: "main") {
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
                Button("New Session…") { model.sheet = .newSession(project: nil) }
                    .keyboardShortcut("n")
                    .disabled(!model.isConnected)
                Button("Add Project…") { model.sheet = .addProject }
                    .disabled(!model.isConnected)
            }
            // Cmd+W works on the chosen session, as it works on a tab in a terminal app. Without a
            // chosen session, it closes the window.
            CommandGroup(replacing: .saveItem) {
                Button(model.selectedSession == nil ? "Close Window" : "Close Session") {
                    if !model.closeSelectedSession() {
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

final class PortalDelegate: NSObject, NSApplicationDelegate {
    // Portal has one window. Without it, the sessions continue in Haven.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
