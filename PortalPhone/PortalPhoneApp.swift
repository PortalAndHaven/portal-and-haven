import CoreText
import SwiftUI
import UIKit

@main
struct PortalPhoneApp: App {
    @State private var model = PhoneModel()
    @State private var settings = PhoneSettings()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        TerminalFonts.register()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(settings)
                .tint(Palette.accent)
        }
        .onChange(of: scenePhase) { _, phase in
            // A question of iOS makes the app inactive for a moment. The question about the local
            // network is an example. Only the background stops the connections.
            switch phase {
            case .background: model.appMoved(toForeground: false)
            case .active: model.appMoved(toForeground: true)
            default: break
            }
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
    @State private var showsPairing = false
    @State private var tab = AppTab.sessions
    // The Haven that the tab Havens shows. The menu of a Haven in the list of sessions sets it.
    @State private var shownHavens: [UUID] = []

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
        #if DEBUG
        .task {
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
            if name == "hide" || name == "show" {
                NotificationCenter.default.post(name: DebugLaunch.keyboardRequest, object: name == "show")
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
