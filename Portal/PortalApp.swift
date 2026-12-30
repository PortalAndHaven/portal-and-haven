import AppKit
import HavenClient
import HavenCore
import HavenCrashReports
import HavenWire
import SwiftUI

@main
struct PortalApp: App {
    static let mainWindow = "main"

    @NSApplicationDelegateAdaptor private var delegate: PortalDelegate
    @State private var mac: MacModel

    // The model of the chosen session, for the menu items that work on it.
    private var model: PortalModel {
        mac.activePortal
    }

    // The notifications follow the model from the start of Portal, also while Portal runs
    // without its window.
    init() {
        // The crash reports come first, so a crash of the start has a report.
        CrashReports.apply(app: .portalForMac, process: "app", isOn: CrashReports.isOn(for: .portalForMac))
        OpenedFiles.ofPortal.removeOld()
        // Portal on the Mac with Haven uses the local socket. It needs no pairing. A Haven on a
        // different Mac is paired, and Portal reaches it over the network.
        let local = PortalModel(connection: HavenConnection(socket: Self.localSocket, client: .portal, name: "Portal on this Mac"), route: .standard)
        let mac = MacModel(local: local)
        _mac = State(initialValue: mac)
        SessionNotifications.shared.follow(mac)
        WindowWatch.shared.follow(mac)
        ExtraKeyMonitor.shared.follow(mac)
        ToolRequests.shared.follow(mac)
        // The update check starts with the app, also when the settings never open.
        AppUpdater.shared.asksAboutADownloadedUpdate(as: .portal(havenName: HavenVariant.current.havenName)) {
            AppIconImage(name: "PortalIcon", size: 56)
        }
    }

    var body: some Scene {
        Window(HavenVariant.current.portalName, id: Self.mainWindow) {
            ContentView()
                .environment(mac)
                .tint(Palette.accent)
                .frame(minWidth: 800, minHeight: 500)
                .onOpenURL { link in
                    mac.open(link)
                }
        }
        .defaultSize(width: 1280, height: 800)
        .windowStyle(.hiddenTitleBar)
        .commands {
            // A locked Portal opens no sheet. SwiftUI can change the off state of an item late,
            // so the action checks the lock too.
            CommandGroup(replacing: .newItem) {
                NewSessionCommand(mac: mac)
                // A terminal at once, with no sheet, as the key for a new tab of a terminal app.
                WindowCommand(title: "New Terminal Session") { mac.startATerminalUnlessLocked() }
                    .keyboardShortcut("l")
                    .disabled(!mac.anyHavenTakesChanges || mac.lock.isLocked)
                WindowCommand(title: "Add Project…") { mac.openUnlessLocked(.addProject) }
                    .disabled(!mac.anyHavenTakesChanges || mac.lock.isLocked)
            }
            // Cmd+W works on the chosen session, as it works on a tab in a terminal app. Without a
            // chosen session, it closes the window. Portal can run without its window. Then the
            // key must not end a session that the user does not see. While a sheet covers the
            // main window, the key does nothing there. The check is here and not in a disabled
            // state of the item: the window "Templates" opens from the sheet "New session", and
            // the key must close that window while the sheet is still open.
            CommandGroup(replacing: .saveItem) {
                Button(mac.screen != .sessions || !model.hasASelectedSession || model.onlyLooks || mac.lock.isLocked || TemplatesWindowKeyboard.shared.hasIt ? "Close Window" : "Close Session") {
                    // A sheet or a question has the keyboard. The key closes nothing then, also
                    // not the session of the window below a question of the window "Templates".
                    guard let window = NSApp.keyWindow, window.sheetParent == nil else {
                        return
                    }
                    if Self.templatesWindowHasTheKeyboard || mac.lock.isLocked {
                        window.performClose(nil)
                    } else if mac.sheet == nil, mac.screen != .sessions || !Self.mainWindowHasTheKeyboard || !model.closeSelectedSession() {
                        window.performClose(nil)
                    }
                }
                .keyboardShortcut("w")
            }
            // The search in the shown session. The items are always on, because SwiftUI can
            // change the off state of an item late. Without a session they do nothing.
            CommandGroup(replacing: .textEditing) {
                Menu("Find") {
                    Button("Find in Session…") { mac.findInTheSession() }
                        .keyboardShortcut("f")
                    Button("Find Older Match") { mac.find.go(.older) }
                        .keyboardShortcut("g")
                    Button("Find Newer Match") { mac.find.go(.newer) }
                        .keyboardShortcut("g", modifiers: [.command, .shift])
                }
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

        Window("Templates", id: TemplatesWindow.id) {
            // Each Haven has its own templates. The window shows those of the Haven that the
            // sheet "New session" had when the user opened the window.
            TemplatesWindow()
                .environment(mac.portal(mac.templatesHaven) ?? mac.local)
                .environment(mac)
                .id(mac.templatesHaven)
                .tint(Palette.accent)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(Self.opensTemplatesAtLaunch ? .presented : .suppressed)
        // A link to a session is for the main window.
        .handlesExternalEvents(matching: [])

        // A `Settings` scene of SwiftUI keeps a title bar of macOS over the title bar of the design.
        // So the settings are a normal window, as in Haven. The command keeps Cmd+comma for it.
        Window("\(HavenVariant.current.portalName) Settings", id: SettingsWindow.id) {
            SettingsWindow()
                .environment(mac)
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(Self.opensSettingsAtLaunch ? .presented : .suppressed)
        // A link to a session is for the main window.
        .handlesExternalEvents(matching: [])
        .commands {
            CommandGroup(after: .appInfo) {
                CheckForUpdatesButton()
            }
            CommandGroup(replacing: .appSettings) {
                OpenSettingsButton()
            }
        }

        MenuBarExtra {
            MenuBarPanel()
                .environment(mac)
        } label: {
            MenuBarLabel()
                .environment(mac)
        }
        .menuBarExtraStyle(.window)

        #if DEBUG
        Window("Panel", id: DebugLaunch.panelWindowID) {
            MenuBarPanel()
                .environment(mac)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(DebugLaunch.showsPanelWindow ? .presented : .suppressed)
        // A link to a session is for the main window. SwiftUI must not open this window for it.
        .handlesExternalEvents(matching: [])
        #endif
    }

    private static var localSocket: URL {
        #if DEBUG
        if DebugLaunch.showsTheFirstStart {
            return DebugLaunch.socketWithNoHaven
        }
        #endif
        return DaemonConnection.standardSocket
    }

    private static var opensTemplatesAtLaunch: Bool {
        #if DEBUG
        DebugLaunch.showsTemplatesWindow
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

    // The panel of the menu bar item can have the keyboard too. It cannot become the main
    // window of the app. The window "Templates" can, and Cmd+W must close it and end no
    // session. The check window of a debug build can too, so its id excludes it.
    private static var mainWindowHasTheKeyboard: Bool {
        guard let window = NSApp.keyWindow, window.canBecomeMain, window !== TemplatesWindow.window else {
            return false
        }
        #if DEBUG
        return window.identifier?.rawValue != DebugLaunch.panelWindowID
        #else
        return true
        #endif
    }

    private static var templatesWindowHasTheKeyboard: Bool {
        guard let window = TemplatesWindow.window else {
            return false
        }
        return window === NSApp.keyWindow
    }

    // In a window that keeps the session keys, the two keys keep their work in a text field: the
    // end and the start of the text. The check is here and not in a disabled state of the two
    // items. SwiftUI can change that state late, and then the keys do not work.
    private func showSession(_ step: SidebarStep) {
        guard let windowWithText = mac.windowThatKeepsTheSessionKeys else {
            // A locked Portal shows no session.
            if !mac.lock.isLocked {
                mac.showSession(step)
            }
            return
        }
        let move = step == .next
            ? #selector(NSResponder.moveToEndOfDocument(_:))
            : #selector(NSResponder.moveToBeginningOfDocument(_:))
        windowWithText.firstResponder?.tryToPerform(move, with: nil)
    }
}

// An item of the menu bar that needs the main window: for a sheet, or for a new session that the
// window then shows. Portal can run without its window.
// "New Session" of the File menu, with Cmd+N. When it starts a session at once, Option+Cmd+N opens
// the window.
private struct NewSessionCommand: View {
    let mac: MacModel

    var body: some View {
        Group {
            if mac.startsANewSessionAtOnce() {
                WindowCommand(title: "New Session") { mac.newSession() }
                    .keyboardShortcut("n")
                    .modifierKeyAlternate(.option) {
                        WindowCommand(title: "New Session…") { mac.newSession(asks: true) }
                            .keyboardShortcut("n", modifiers: [.command, .option])
                    }
            } else {
                WindowCommand(title: "New Session…") { mac.newSession() }
                    .keyboardShortcut("n")
            }
        }
        .disabled(!mac.anyHavenTakesChanges || mac.lock.isLocked)
    }
}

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
