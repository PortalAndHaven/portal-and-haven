import HavenClient
import HavenLink
import SwiftUI

// The sizes of the designs for the iPad.
enum PadSize {
    static let sidebarWidth: CGFloat = 300
    static let sidebarRadius: CGFloat = 26
    // Between the edge of the window and the sidebar or the terminal.
    static let edge: CGFloat = 8
    // Below the status bar.
    static let top: CGFloat = 6
    static let terminalRadius: CGFloat = 18
    static let terminalInsets = UIEdgeInsets(top: 14, left: 18, bottom: 14, right: 18)
    // An upright iPad is at most 1032 points wide, and an iPad mini on its side 1133 points. In a
    // window that is less wide, a session has the whole width and the sidebar opens over it.
    static let widthForASidebarNextToASession: CGFloat = 1100
}

// What "Show Sidebar" or "Hide Sidebar" of the menu bar does in the window that has the keyboard.
struct PadSidebarSwitch {
    let sidebarShows: Bool
    let change: () -> Void
}

extension FocusedValues {
    // Nil for a window where the sidebar cannot hide.
    @Entry var padSidebarSwitch: PadSidebarSwitch?
}

// Portal in a wide window of the iPad: the sidebar with each session, and next to it Overview, a
// session, the Havens or the settings. A narrow window shows the tabs of the iPhone.
struct PadRoot: View {
    @Environment(PhoneModel.self) private var model
    let navigation: PhoneNavigation
    let questions: ListQuestions
    let addHaven: () -> Void
    @State private var drag: PadDrag

    init(model: PhoneModel, navigation: PhoneNavigation, questions: ListQuestions, addHaven: @escaping () -> Void) {
        self.navigation = navigation
        self.questions = questions
        self.addHaven = addHaven
        _drag = State(initialValue: PadDrag(model: model))
    }

    // Only a session can have the whole window. The other screens always have the sidebar next to them.
    @AppStorage("padSidebarIsHidden") private var sidebarIsHidden = false
    @State private var sidebarIsOverTheSession = false
    private let keyboard = PadKeyboard.shared
    @State private var coveredByTheKeyboard: CGFloat = 0
    @State private var window = PadWindow()
    @State private var windowWidth: CGFloat = 0
    @State private var searchText = ""

    private var hasRoomForBoth: Bool {
        windowWidth >= PadSize.widthForASidebarNextToASession
    }

    // Nil while a different screen shows. A session of a Haven that is gone has no screen.
    private var shown: (route: SessionRoute, portal: PortalModel)? {
        navigation.shownSession.flatMap { route in
            model.portals[route.haven].map { (route, $0) }
        }
    }

    private var sidebarIsNextToTheScreen: Bool {
        shown == nil || (hasRoomForBoth && !sidebarIsHidden)
    }

    private var sidebarSwitch: PadSidebarSwitch? {
        if let showSidebar, !sidebarIsOverTheSession {
            return PadSidebarSwitch(sidebarShows: false, change: showSidebar)
        }
        return hideSidebar.map { PadSidebarSwitch(sidebarShows: true, change: $0) }
    }

    private var roomAtTheBottom: CGFloat {
        PadSize.edge + coveredByTheKeyboard
    }

    var body: some View {
        // SwiftUI moves a screen up when the keyboard opens and the screen does not fit above it. The
        // reader keeps the layout at the top of the window, and the layout makes room itself.
        GeometryReader { window in
            layout(widthOfTheWindowButtons: window.containerCornerInsets.topLeading.width)
                .frame(width: window.size.width, height: window.size.height, alignment: .topLeading)        }
        // In two steps, the safe area of the home indicator comes back while the keyboard shows.
        .ignoresSafeArea(.all, edges: [.horizontal, .bottom])
        .background(Palette.windowBackground)
        .background(PadWindowReader(found: window, onWindow: measureTheKeyboard))
        .environment(\.isNextToTheSidebar, true)
        .environment(drag)
        .onGeometryChange(for: CGSize.self) { window in
            window.size
        } action: { size in
            windowWidth = size.width
            keyboard.measureAgain()
        }
        .onChange(of: keyboard.changes, measureTheKeyboard)
        .onChange(of: navigation.shownSession) {
            sidebarIsOverTheSession = false
        }
        // After a turn, the window can have room for the sidebar next to the session. A sidebar that the
        // user opened over the session then moves there, also when it was hidden before the turn.
        .onChange(of: hasRoomForBoth) {
            if hasRoomForBoth, sidebarIsOverTheSession {
                sidebarIsHidden = false
            }
            sidebarIsOverTheSession = false
        }
        .focusedSceneValue(\.padSidebarSwitch, sidebarSwitch)
        .listQuestions(questions, problemsOf: model.havens.map(\.id).filter { $0 != shown?.route.haven }, open: navigation.show)
        // The sidebar next to a session comes and goes with no animation. The engine wraps the text of
        // the terminal again for each width that it gets.
        .animation(.snappy(duration: 0.25), value: sidebarIsOverTheSession)
    }

    private func measureTheKeyboard() {
        let now = keyboard.height(in: window.window)
        if now != coveredByTheKeyboard {
            coveredByTheKeyboard = now
        }
    }

    private func layout(widthOfTheWindowButtons: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 0) {
            if sidebarIsNextToTheScreen {
                sidebar
                    .padding(.bottom, roomAtTheBottom)
            }
            screen
                .environment(\.widthOfTheWindowButtons, sidebarIsNextToTheScreen ? 0 : widthOfTheWindowButtons)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.top, PadSize.top)
        .padding(.horizontal, PadSize.edge)
        .overlay(alignment: .topLeading) {
            if sidebarIsOverTheSession, !sidebarIsNextToTheScreen {
                sidebarOverTheSession
            }
        }
        .environment(\.widthOfTheWindowButtons, widthOfTheWindowButtons)
    }

    private var sidebar: some View {
        PadSidebar(navigation: navigation, questions: questions, searchText: $searchText, hide: hideSidebar)
            .frame(width: PadSize.sidebarWidth)
    }

    // As in the drawing "Session · iPad · Portrait · Sidebar".
    private var sidebarOverTheSession: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.15)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    sidebarIsOverTheSession = false
                }
                .accessibilityLabel("Hide sidebar")
                .accessibilityAddTraits(.isButton)
                .transition(.opacity)
            sidebar
                .shadow(color: .black.opacity(0.2), radius: 20, y: 12)
                .padding(.top, PadSize.top)
                .padding(.leading, PadSize.edge)
                .padding(.bottom, roomAtTheBottom)
                .transition(.move(edge: .leading).combined(with: .opacity))
        }
    }

    // Nil while no session shows, because the sidebar then has nothing to make room for.
    private var hideSidebar: (() -> Void)? {
        guard shown != nil else {
            return nil
        }
        return {
            if sidebarIsOverTheSession {
                sidebarIsOverTheSession = false
            } else {
                sidebarIsHidden = true
            }
        }
    }

    // Nil while the sidebar is next to the session.
    private var showSidebar: (() -> Void)? {
        guard !sidebarIsNextToTheScreen else {
            return nil
        }
        return {
            if hasRoomForBoth {
                sidebarIsHidden = false
            } else {
                sidebarIsOverTheSession = true
            }
        }
    }

    private func session(_ route: SessionRoute, in portal: PortalModel) -> some View {
        SessionScreen(portal: portal, route: route, showSidebar: showSidebar, leave: { navigation.showTheList() }, showContinued: { continued in
            navigation.showContinued(SessionRoute(haven: route.haven, session: continued), inPlaceOf: route)
        })
        .id(route)
        .padding(.leading, sidebarIsNextToTheScreen ? PadSize.edge : 0)
        .padding(.bottom, roomAtTheBottom)
    }

    @ViewBuilder private var screen: some View {
        switch navigation.tab {
        case .sessions:
            if let shown {
                session(shown.route, in: shown.portal)
            } else {
                PadOverview(navigation: navigation, questions: questions)
            }
        case .havens:
            PadHavens(navigation: navigation, addHaven: addHaven)
        case .settings:
            PadSettings()
        }
    }
}
