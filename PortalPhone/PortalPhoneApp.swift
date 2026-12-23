import CoreText
import HavenClient
import HavenCrashReports
import SwiftUI
import UIKit

@main
struct PortalPhoneApp: App {
    @UIApplicationDelegateAdaptor(PhoneAppDelegate.self) private var appDelegate
    @State private var model: PhoneModel
    @State private var settings: PhoneSettings
    // The lock starts and stops the connections of the model. The app keeps it for that work.
    private let lock: AppLock

    init() {
        // The crash reports come first, so a crash of the start has a report.
        CrashReports.apply(app: .portalForIPhone, process: "app", isOn: CrashReports.isOn(for: .portalForIPhone))
        TerminalFonts.register()
        // iOS can stop Portal while a file shows.
        OpenedFiles.ofPortal.removeAll()
        let model = PhoneModel()
        let settings = PhoneSettings()
        _model = State(initialValue: model)
        _settings = State(initialValue: settings)
        lock = AppLock(settings: settings, model: model)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(settings)
                .environment(PhoneNotifications.shared)
                .tint(Palette.accent)
        }
        .onChange(of: settings.screenOrientation) { _, orientation in
            orientation.turnTheScreen()
        }
    }
}

// SwiftUI has no setting for the orientations of an app. iOS asks the app delegate.
final class PhoneAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        PhoneSettings.storedScreenOrientation.orientations
    }
}

extension ScreenOrientation {
    var orientations: UIInterfaceOrientationMask {
        switch self {
        case .automatic: .allButUpsideDown
        case .portrait: .portrait
        case .landscape: .landscape
        }
    }

    // iOS asks for the orientations again only on request. Without the geometry update, the
    // screen stays as it is until the user turns the iPhone.
    @MainActor
    func turnTheScreen() {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientations))
        }
    }
}

struct RootView: View {
    enum AppTab: String {
        case sessions
        case havens
        case settings
    }

    @Environment(PhoneModel.self) private var model
    @Environment(PhoneNotifications.self) private var notifications
    #if DEBUG
    @Environment(PhoneSettings.self) private var settings
    @State private var fileOfTheLaunchArguments: ShownFile?
    #endif
    @State private var showsPairing = false
    @State private var tab = AppTab.sessions
    // The Haven that the tab Havens shows. The menu of a Haven in the list of sessions sets it.
    @State private var shownHavens: [UUID] = []
    @State private var sideSafeArea: CGFloat = 0

    var body: some View {
        Group {
            if model.havens.isEmpty {
                FirstStartScreen {
                    showsPairing = true
                }
                .designTextColors()
            } else {
                // Each tab sets the text colors of the design for its own content. On the
                // `TabView` they also change the icons of the tab bar: an icon is then black in
                // the dark look.
                TabView(selection: $tab) {
                    Tab(value: AppTab.sessions) {
                        SessionsScreen { haven in
                            shownHavens = [haven]
                            tab = .havens
                        }
                        .designTextColors()
                    } label: {
                        Label("Sessions", icon: .squareTerminal, size: 20)
                    }
                    Tab(value: AppTab.havens) {
                        HavensScreen(path: $shownHavens) {
                            showsPairing = true
                        }
                        .designTextColors()
                    } label: {
                        Label("Havens", icon: .monitor, size: 20)
                    }
                    Tab(value: AppTab.settings) {
                        SettingsScreen()
                            .designTextColors()
                    } label: {
                        Label("Settings", icon: .settings, size: 20)
                    }
                }
            }
        }
        // A screen that goes to the left and the right edge cannot read this safe area itself.
        .onGeometryChange(for: CGFloat.self) { screen in
            max(screen.safeAreaInsets.leading, screen.safeAreaInsets.trailing)
        } action: { inset in
            sideSafeArea = inset
        }
        .environment(\.sideSafeArea, sideSafeArea)
        .sheet(isPresented: $showsPairing, onDismiss: model.closePairing) {
            PairingSheet {
                tab = .sessions
            }
        }
        // The camera app of iOS opens Portal with the link of the QR code of Haven.
        .onOpenURL { link in
            model.askToPair(with: link)
            showsPairing = true
        }
        // A tap on a notification shows the list of sessions. The list then opens the session.
        .onChange(of: notifications.openRequest, initial: true) { _, request in
            if request != nil {
                tab = .sessions
            }
        }
        #if DEBUG
        .fullScreenCover(item: $fileOfTheLaunchArguments) { FileViewer(shown: $0) }
        .task {
            if let file = DebugLaunch.fileToShow.flatMap({ try? OpenedFile(copyOf: $0) }) {
                fileOfTheLaunchArguments = ShownFile(file: file, line: DebugLaunch.lineOfTheFile)
            }
            tab = DebugLaunch.tab.flatMap(AppTab.init) ?? tab
            if let link = DebugLaunch.pairLink {
                model.pair(with: link)
            }
            if let link = DebugLaunch.askLink {
                model.askToPair(with: link)
            }
            if let step = DebugLaunch.pairingStep {
                model.show(step)
            }
            if DebugLaunch.showsPairing {
                showsPairing = true
            }
            await turnTheScreenOfTheLaunchArguments()
        }
        #endif
    }
}

#if DEBUG
extension RootView {
    // Nothing can turn the simulator. So the app asks iOS for each orientation itself: the first
    // one after 8 seconds and each next one 6 seconds later.
    fileprivate func turnTheScreenOfTheLaunchArguments() async {
        for (index, name) in DebugLaunch.turns.enumerated() {
            try? await Task.sleep(for: .seconds(index == 0 ? 8 : 6))
            if DebugLaunch.terminalRequests.contains(name) {
                NotificationCenter.default.post(name: DebugLaunch.terminalRequest, object: name)
                continue
            }
            if name.hasPrefix("set-"), let orientation = ScreenOrientation(rawValue: String(name.dropFirst(4))) {
                settings.screenOrientation = orientation
                continue
            }
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            scene?.requestGeometryUpdate(.iOS(interfaceOrientations: name == "landscape" ? .landscapeRight : .portrait))
        }
    }
}
#endif

// The iPhone does not have the font of the Ghostty config of the Mac. Portal brings Inconsolata.
// Other fonts come in phase 4.
enum TerminalFonts {
    static func register() {
        for name in ["Inconsolata-Regular", "Inconsolata-Bold"] {
            guard let file = Bundle.main.url(forResource: name, withExtension: "ttf") else {
                continue
            }
            CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
        }
    }
}
