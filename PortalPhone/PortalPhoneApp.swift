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
        PadOrientationLock.start()
        // iOS can stop Portal while a file shows.
        OpenedFiles.ofPortal.removeAll()
        let model = PhoneModel()
        let settings = PhoneSettings()
        _model = State(initialValue: model)
        _settings = State(initialValue: settings)
        lock = AppLock(settings: settings, model: model)
    }

    var body: some Scene {
        WindowGroup(for: SessionWindow.self) { $window in
            RootView(sessionOfTheWindow: window?.route)
                .environment(model)
                .environment(settings)
                .environment(PhoneNotifications.shared)
                .tint(Palette.accent)
        }
        .onChange(of: settings.screenOrientation) { _, orientation in
            orientation.turnTheScreen()
        }
        .commands {
            PadCommands(model: model, lock: lock)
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
        case .automatic: ThisDevice.isAnIPad ? .all : .allButUpsideDown
        case .portrait: .portrait
        case .landscape: .landscape
        }
    }

    // iOS asks for the orientations again only on request. Without the geometry update, the
    // screen stays as it is until the user turns the iPhone. On the iPad, it stays in each case.
    @MainActor
    func turnTheScreen() {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientations))
        }
        PadOrientationLock.askAgain()
    }
}

struct RootView: View {
    @Environment(PhoneModel.self) private var model
    @Environment(PhoneNotifications.self) private var notifications
    #if DEBUG
    @Environment(PhoneSettings.self) private var settings
    @State private var fileOfTheLaunchArguments: ShownFile?
    #endif
    @Environment(\.isAWideWindowOfTheIPad) private var isAWideWindowOfTheIPad
    @Environment(\.scenePhase) private var scenePhase
    // Nil for a window that opens at the list.
    let sessionOfTheWindow: SessionRoute?
    @State private var hasOpenedTheSession = false
    @State private var navigation = PhoneNavigation()
    @State private var questions = ListQuestions()
    @State private var showsPairing = false
    @State private var sideSafeArea: CGFloat = 0

    var body: some View {
        Group {
            if model.havens.isEmpty {
                FirstStartScreen {
                    showsPairing = true
                }
                .designTextColors()
            } else if isAWideWindowOfTheIPad {
                PadRoot(model: model, navigation: navigation, questions: questions) {
                    showsPairing = true
                }
                .designTextColors()
            } else {
                // Each tab sets the text colors of the design for its own content. On the
                // `TabView` they also change the icons of the tab bar: an icon is then black in
                // the dark look.
                TabView(selection: $navigation.tab) {
                    Tab(value: AppTab.sessions) {
                        SessionsScreen(navigation: navigation, questions: questions) {
                            showsPairing = true
                        }
                        .designTextColors()
                    } label: {
                        Label("Sessions", icon: .squareTerminal, size: 20)
                    }
                    Tab(value: AppTab.havens) {
                        HavensScreen(path: $navigation.shownHavens) {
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
        .onGeometryChange(for: CGSize.self) { screen in
            screen.size
        } action: { _ in
            PadOrientationLock.askAgain()
        }
        .sheet(isPresented: $showsPairing, onDismiss: model.closePairing) {
            PairingSheet {
                navigation.showTheList()
            }
        }
        // The camera app of iOS opens Portal with the link of the QR code of Haven.
        .onOpenURL { link in
            model.askToPair(with: link)
            showsPairing = true
        }
        // The user tapped a notification. Its session opens, also while Portal still connects: the
        // screen of a session can show before Haven listed the session.
        .onChange(of: notifications.openRequest, initial: true) {
            openTheSessionThatWaits()
        }
        .onChange(of: scenePhase) {
            openTheSessionThatWaits()
        }
        .onChange(of: navigation.theOpenedSessionIsListed(in: model)) { _, isListed in
            if let isListed {
                navigation.checkedTheOpenedSession(isListed: isListed, in: model)
            }
        }
        // A different window can remove a Haven.
        .onChange(of: model.havens.map(\.id)) { _, havens in
            navigation.leaveTheHavens(except: havens)
        }
        .focusedSceneValue(navigation)
        .focusedSceneValue(questions)
        #if DEBUG
        .fullScreenCover(item: $fileOfTheLaunchArguments) { FileViewer(shown: $0) }
        .task {
            await navigation.openTheScreenOfTheLaunchArguments(in: model, questions: questions)
        }
        .task {
            if let url = DebugLaunch.fileToShow, let file = try? OpenedFile(copyOf: url) {
                fileOfTheLaunchArguments = ShownFile(file: file, line: DebugLaunch.lineOfTheFile, folder: PageFolder(on: url.deletingLastPathComponent()))
            }
            navigation.tab = DebugLaunch.tab.flatMap(AppTab.init) ?? navigation.tab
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

    // The session of a new window comes first. So it never takes the place of the session of the
    // notification.
    //
    // The iPad can have more windows. The first one that the user can see opens the notification, and
    // the others then find no request.
    private func openTheSessionThatWaits() {
        if let sessionOfTheWindow, !hasOpenedTheSession {
            navigation.open(sessionOfTheWindow, in: model)
        }
        hasOpenedTheSession = true
        guard scenePhase != .background, let request = notifications.openRequest else {
            return
        }
        notifications.openRequest = nil
        navigation.open(request, in: model, expandsItsPlace: true)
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
