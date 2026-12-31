import HavenClient
import HavenCore
import HavenLink
import SwiftUI
import UIKit

struct SessionScreen: View {
    @Environment(PhoneModel.self) private var model
    @Environment(PhoneSettings.self) private var settings
    @Environment(PhoneNotifications.self) private var notifications
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isOnItsSide) private var isOnItsSide
    @Environment(\.sideSafeArea) private var sideSafeArea
    @Environment(\.isNextToTheSidebar) private var isNextToTheSidebar
    @Environment(\.widthOfTheWindowButtons) private var widthOfTheWindowButtons
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
    let portal: PortalModel
    let route: SessionRoute
    let navigation: PhoneNavigation
    // Shows the sidebar of the iPad that hides next to this session. Nil while the sidebar shows.
    let showSidebar: (() -> Void)?
    // Closes this screen next to the sidebar of the iPad. Nil for a screen that iOS closes itself.
    let leave: (() -> Void)?

    @State private var parts: SessionParts
    // A session that ended before this screen opened has no screen. Haven does not keep the text
    // of a terminal.
    @State private var hasScreen: Bool
    // One more for each new terminal view of the session. A new view connects again.
    @State private var paneNumber = 0
    // Why the terminal view has no connection, while the session still runs.
    @State private var streamProblem: String?
    @State private var showsRename = false
    // The sheet of "New group…" of the menu "Move to".
    @State private var showsNewGroup = false
    @State private var asksToEnd = false
    // The last state of the session. The screen keeps it after the session left the list.
    @State private var lastKnown: SessionSummary?
    // A new session can show here before Haven listed it.
    @State private var wasListed: Bool
    @State private var widthBetweenTheSafeAreas: CGFloat = 0
    // The room around the text of the terminal has the color of the terminal on the iPad.
    @State private var terminalBackground = Color.black

    init(portal: PortalModel, route: SessionRoute, navigation: PhoneNavigation, showSidebar: (() -> Void)? = nil, leave: (() -> Void)? = nil) {
        self.portal = portal
        self.route = route
        self.navigation = navigation
        self.showSidebar = showSidebar
        self.leave = leave
        _parts = State(initialValue: navigation.parts(of: route))
        let session = portal.snapshot.session(route.session)
        _lastKnown = State(initialValue: session)
        _wasListed = State(initialValue: portal.snapshot.listsSession(route.session))
        _hasScreen = State(initialValue: session?.isEnded != true)
    }

    private var id: SessionID {
        route.session
    }

    private var controls: TerminalControls { parts.controls }
    private var sender: FileSender { parts.sender }
    private var opener: FileOpener { parts.opener }

    private var shownFile: ShownFile? {
        get { parts.shownFile }
        nonmutating set { parts.shownFile = newValue }
    }

    private var session: SessionSummary? {
        portal.snapshot.session(id) ?? lastKnown
    }

    // A new session can show here before Haven listed it. So a session that Portal does not
    // know yet counts as a session that runs.
    private var runs: Bool {
        session?.isEnded != true
    }

    // A session can end while its terminal has no connection. The terminal then shows an older screen.
    private var showsTheLastScreen: Bool {
        hasScreen && !controls.isBehind
    }

    // False behind the lock screen of Portal. Also false for a window of the iPad in the background,
    // while Portal is in use in a different window.
    private var theUserCanSeeTheWindow: Bool {
        model.isInUse && scenePhase != .background
    }

    // Without a color in the config file, the engine uses this one.
    private static let backgroundOfTheEngine: UInt32 = 0x282C34

    private static func background(inFileAt path: String?) -> Color {
        let hex = EngineConfig.background(inFileAt: path) ?? backgroundOfTheEngine
        return Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    private func close() {
        if let leave {
            leave()
        } else {
            dismiss()
        }
    }

    // Haven takes a session that needs a close out of the list. That closes this screen.
    private func close(_ session: SessionSummary) {
        if session.needsClose {
            portal.close(session)
        } else {
            close()
        }
    }

    // The screen next to the sidebar of the iPad, as in the drawings "Session · iPad": a title bar of
    // its own, and the terminal as a panel with round corners.
    private var nextToTheSidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if let showSidebar {
                    Button(action: showSidebar) {
                        PadBarIcon(icon: .panelLeft)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Show sidebar")
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(session?.displayName ?? "Session")
                        .font(.system(size: 20, weight: .bold))
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                    Text(place)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if portal.isOffline {
                    PadOfflineBadge()
                } else if portal.onlyLooks {
                    SharingBadge(kind: .viewOnly, isLarge: true)
                } else if let session {
                    if portal.isShared(session.id) {
                        SharingBadge(kind: .shared, isLarge: true)
                    }
                    StateBadge(session: session, isLarge: true)
                }
                if !portal.onlyLooks {
                    imageMenu
                }
                menu
            }
            .padding(.leading, max(showSidebar == nil ? 16 : 8, widthOfTheWindowButtons - PadSize.edge))
            .padding(.trailing, 8)
            .frame(height: 64)

            if portal.isOffline {
                WarningBanner(text: portal.lostConnectionText, radius: 10, verticalPadding: 10, horizontalPadding: 16, retry: portal.retry)
            }
            if let session, session.isEnded {
                PadEndedPanel(session: session, hasScreen: showsTheLastScreen) {
                    close(session)
                } continueSession: {
                    portal.continueSession(session)
                }
                .padding(.vertical, 8)
            }

            ZStack {
                terminalBackground
                if hasScreen, portal.hasTheRulesForATerminal {
                    PhoneTerminal(
                        session: id,
                        route: portal.route,
                        onlyLooks: portal.onlyLooks,
                        configFile: portal.engineConfig,
                        settings: settings,
                        controls: controls,
                        insets: PadSize.terminalInsets,
                        onSize: { portal.lastTerminalSize = $0 },
                        onEnd: ended
                    )
                    .id(paneNumber)
                }
                if !portal.isConnected {
                    Color.black.opacity(portal.hidesTheTextOfHaven ? 1 : 0.5)
                }
                if let streamProblem, runs, portal.isConnected {
                    StreamProblem(reason: streamProblem, openAgain: openAgain)
                }
            }
            .clipShape(.rect(cornerRadius: PadSize.terminalRadius))
            .overlay(alignment: .bottom) {
                if let note = sender.note ?? opener.note {
                    SendingNote(text: note)
                        .padding(.bottom, Self.roomBelowTheNote)
                }
            }
        }
    }

    var body: some View {
        Group {
            if isNextToTheSidebar {
                nextToTheSidebar
                    // The terminal keeps its connection below the file.
                    .overlay {
                        if let shownFile {
                            FileViewer(shown: shownFile) {
                                self.shownFile = nil
                                controls.viewerClosed()
                            }
                            .onDisappear { parts.viewerDisappeared(of: shownFile) }
                            .id(shownFile.id)
                        }
                    }
            } else {
                // Next to the sidebar, `PadRoot` makes the room for the keyboard.
                onTheWholeScreen
                    .ignoresSafeArea(.keyboard)
            }
        }
        // The user can read a session for a long time with no touch.
        .keepsTheScreenOn(while: settings.keepsScreenOn && runs && theUserCanSeeTheWindow)
        // The notifications of a session on the screen leave the list of iOS.
        .whileItShows(and: theUserCanSeeTheWindow) {
            notifications.sessionOpened(route)
        } end: {
            notifications.sessionClosed(route)
        }
        .onGeometryChange(for: CGFloat.self) { screen in
            screen.size.width
        } action: { width in
            widthBetweenTheSafeAreas = width
        }
        .background(Palette.windowBackground)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                title
            }
            ToolbarItem(placement: .topBarTrailing) {
                menu
            }
        }
        .toolbarVisibility(controls.hidesTitleBar(onItsSide: isOnItsSide, settings: settings) ? .hidden : .visible, for: .navigationBar)
        // The view connects again after a lost connection to Haven. It does the same with a new
        // config for the engine. The last screen of an ended session stays.
        .onChange(of: portal.connectionCount) {
            openAgain()
        }
        .onChange(of: portal.engineConfigCount) {
            openAgain()
        }
        .onChange(of: portal.engineConfigCount, initial: true) {
            terminalBackground = Self.background(inFileAt: portal.engineConfig)
        }
        .onChange(of: settings.textSize) {
            controls.useTextSizeOfTheSetting()
        }
        .onChange(of: portal.isConnected, initial: true) { _, isConnected in
            controls.hasConnection = isConnected
            // The view opens again when the sessions of the new connection arrive. Until then,
            // the message of the old view must not show.
            if isConnected {
                streamProblem = nil
            }
        }
        // A file of the Mac is text of Haven too. Its copy leaves this device with the viewer.
        .onChange(of: portal.hidesTheTextOfHaven, initial: true) { _, hides in
            guard hides, let shown = shownFile else {
                return
            }
            shown.file.remove()
            shownFile = nil
            if isNextToTheSidebar {
                controls.viewerClosed()
            }
        }
        .onChange(of: portal.snapshot.session(id)) { _, current in
            if let current {
                lastKnown = current
            }
            let isListed = portal.snapshot.listsSession(id)
            if isListed {
                wasListed = true
            }
            // A session that left the list also leaves this screen, as in Portal on the Mac.
            // A session that crashed stays in the list until the user closes it. The session
            // that continues an ended session takes its place on this screen.
            if wasListed, !isListed, portal.snapshot.isLoaded {
                if let continued = portal.snapshot.sessionThatContinues(id) {
                    navigation.showContinued(SessionRoute(haven: route.haven, session: continued.id), inPlaceOf: route)
                } else {
                    close()
                }
            } else if !runs {
                controls.closeKeyboard()
            }
        }
        // A Haven that the user pairs again gets a new model.
        .onChange(of: ObjectIdentifier(portal), initial: true) { before, now in
            connectTheControls()
            if before != now {
                openAgainWhenHavenIsReady()
            }
        }
        .onChange(of: controls.returns) {
            openAgainWhenHavenIsReady()
        }
        .onAppear {
            navigation.appeared(parts)
        }
        .onDisappear {
            navigation.disappeared(parts)
        }
        .fullScreenCover(item: fileOnTheWholeScreen) {
            // In a window that got wide, the file still shows next to the sidebar.
            if shownFile == nil {
                controls.viewerClosed()
            }
        } content: { shown in
            FileViewer(shown: shown)
                .onDisappear { parts.viewerDisappeared(of: shown) }
        }
        .sheet(item: picker(for: [.photoLibrary, .file])) { source in
            Group {
                if source == .file {
                    FilePicker(onEnd: picked)
                } else {
                    PhotoPicker(onEnd: picked)
                }
            }
            .ignoresSafeArea()
        }
        .fullScreenCover(item: picker(for: [.camera])) { _ in
            CameraPicker(onEnd: picked)
                .ignoresSafeArea()
        }
        .sheet(isPresented: $showsRename) {
            if let session {
                RenameSessionSheet(portal: portal, session: session)
            }
        }
        .sheet(isPresented: $showsNewGroup) {
            if let session {
                NewGroupSheet(portal: portal, project: session.project, taking: session)
            }
        }
        .accentBelowTheAlerts()
        .alert("End \(session?.displayName ?? "this session")?", isPresented: $asksToEnd) {
            Button("Cancel", role: .cancel) {}
            Button("End session", role: .destructive) {
                if let session {
                    portal.end(session)
                }
            }
        } message: {
            Text("This session ends right away, and any unfinished task stops. Changes it already made to files stay in the folder.")
        }
        .alert("Open this link?", isPresented: asksAboutALink, presenting: controls.linkToConfirm) { link in
            Button("Open") {
                UIApplication.shared.open(link)
            }
            Button("Cancel", role: .cancel) {}
        } message: { link in
            Text("The program in this session created this link. Only open it if you know what it does.\n\n\(link.absoluteString)")
        }
        .alert("That didn't work", isPresented: hasProblem) {
            Button("OK") {}
        } message: {
            Text(portal.problem ?? "")
        }
        .textColorInTheAlerts()
        #if DEBUG
        .task {
            try? await Task.sleep(for: .seconds(2))
            switch DebugLaunch.question {
            case "end": asksToEnd = true
            case "rename", "rename-empty": showsRename = true
            case "new-group": showsNewGroup = true
            case "link": controls.linkToConfirm = URL(string: "ssh://build.example.com")
            case "problem": portal.problem = HavenRequestError.offline.localizedDescription
            case "other-problem": model.portals.values.first { $0 !== portal }?.problem = HavenRequestError.offline.localizedDescription
            default: break
            }
        }
        #endif
    }

    private var onTheWholeScreen: some View {
        VStack(spacing: 0) {
            if portal.isOffline {
                WarningBanner(
                    text: portal.lostConnectionText,
                    textSize: 13,
                    iconSize: 16,
                    radius: 0,
                    verticalPadding: 10,
                    horizontalPadding: 16,
                    reachesTheSides: true,
                    retry: portal.retry
                )
            }

            // The terminal goes down to the edge of the screen. Its own layout keeps the text
            // above the keyboard and above the home indicator. On an iPhone on its side the
            // terminal also goes to the left and the right edge. Its layout keeps the paddings
            // of the design there.
            ZStack {
                Color.black
                    .ignoresSafeArea(edges: [.bottom, .horizontal])
                if hasScreen, portal.hasTheRulesForATerminal {
                    PhoneTerminal(
                        session: id,
                        route: portal.route,
                        onlyLooks: portal.onlyLooks,
                        configFile: portal.engineConfig,
                        settings: settings,
                        controls: controls,
                        onSize: { portal.lastTerminalSize = $0 },
                        onEnd: ended
                    )
                    .id(paneNumber)
                    .ignoresSafeArea(edges: [.bottom, .horizontal])
                }
                if !portal.isConnected {
                    Color.black.opacity(portal.hidesTheTextOfHaven ? 1 : 0.5)
                        .ignoresSafeArea(edges: [.bottom, .horizontal])
                }
                if let streamProblem, runs, portal.isConnected {
                    // The terminal goes below the keyboard. The message must stay in the part
                    // that the user sees.
                    GeometryReader { area in
                        let visible = area.size.height + area.safeAreaInsets.bottom - controls.coveredByTheKeyboard
                        StreamProblem(reason: streamProblem, openAgain: openAgain)
                            .frame(width: area.size.width, height: max(0, visible))
                    }
                }
            }
            .overlay {
                if hasScreen, !controls.keyboardIsOpen, runs, portal.takesChanges {
                    // The design measures the place of the button from the edges of the screen.
                    KeyboardButton {
                        controls.openKeyboard()
                    }
                    .padding(.trailing, SideLayout.contentPadding(for: sideSafeArea))
                    .padding(.bottom, isOnItsSide ? 29 : 42)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .ignoresSafeArea(.container, edges: [.bottom, .horizontal])
                }
            }

            .overlay(alignment: .bottom) {
                if let note = sender.note ?? opener.note {
                    SendingNote(text: note)
                        .padding(.bottom, controls.coveredByTheKeyboard + Self.roomBelowTheNote)
                        .ignoresSafeArea(.container, edges: .bottom)
                }
            }

            if let session, session.isEnded {
                EndedPanel(session: session, hasScreen: showsTheLastScreen) {
                    close(session)
                } continueSession: {
                    portal.continueSession(session)
                }
            }
        }
    }

    // On the iPad the viewer is a part of this screen.
    private var fileOnTheWholeScreen: Binding<ShownFile?> {
        Binding(get: { isNextToTheSidebar ? nil : shownFile }, set: { shownFile = $0 })
    }

    private var asksAboutALink: Binding<Bool> {
        Binding(get: { controls.linkToConfirm != nil }, set: { if !$0 { controls.linkToConfirm = nil } })
    }

    private var hasProblem: Binding<Bool> {
        Binding(get: { portal.problem != nil }, set: { if !$0 { portal.problem = nil } })
    }

    private func picker(for sources: [ImageSource]) -> Binding<ImageSource?> {
        Binding(
            get: { controls.imageSource.flatMap { sources.contains($0) ? $0 : nil } },
            set: { if $0 == nil { controls.pickerClosed() } }
        )
    }

    private func picked(_ files: [OutgoingFile]) {
        controls.pickerClosed()
        controls.add(files)
    }

    // The bar of iOS draws this view. So the two texts name their colors themselves. On an
    // iPhone on its side, the design has the name and the state in one row.
    private var title: some View {
        let layout = isOnItsSide ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 2))

        return layout {
            Text(session?.displayName ?? "Session")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Palette.label)
                .lineLimit(1)
            HStack(spacing: 5) {
                if portal.isOffline {
                    Icon(.wifiOff, size: 14)
                } else if portal.onlyLooks {
                    Icon(.eye, size: 14)
                } else if let session {
                    StateIcon(session: session)
                }
                Text(stateLine)
                    .font(.system(size: 12))
                    .lineLimit(1)
                if portal.isShared(id) {
                    Icon(.users, size: 14, label: "Shared")
                        .foregroundStyle(Palette.accent)
                }
            }
            .foregroundStyle(Palette.secondaryLabel)
        }
        // In one row the bar of iOS gives this view less width than it needs. The state is then
        // cut off. So the view takes its own width. The room between the two buttons is its
        // maximum.
        .frame(maxWidth: isOnItsSide ? max(widthBetweenTheSafeAreas - Self.roomOfTheBarButtons, 0) : nil)
        .fixedSize(horizontal: isOnItsSide, vertical: false)
    }

    // One button at each side, with the same room between it and the title.
    private static let roomOfTheBarButtons: CGFloat = 112
    // Between the note "Sending image…" and the row of keys, or the home indicator.
    private static let roomBelowTheNote: CGFloat = 14

    // With more than one Haven the line starts with the name of the Haven, as in the design.
    // The icon in front of the line then shows the state.
    private var stateLine: String {
        guard let session else {
            return portal.havenName
        }
        guard !portal.onlyLooks else {
            return "\(SharingTexts.shared(by: portal.havenName)) · \(portal.isOffline ? "Offline" : SharingTexts.viewOnly)"
        }
        let project = portal.path(of: session)
        if model.listed.hasMoreHavens {
            return model.place(of: session, in: portal, haven: portal.havenName)
        }
        let place = project.isEmpty ? portal.havenName : project
        guard portal.isOffline || session.hasAStateOfItsOwn else {
            return place
        }
        let state = portal.isOffline ? "Offline" : session.stateLabel
        return project.isEmpty ? state : "\(place) · \(state)"
    }

    // The line below the name on the iPad. The badge at the right shows the state.
    private var place: String {
        guard let session else {
            return portal.havenName
        }
        return model.place(of: session, in: portal, haven: portal.havenName)
    }

    // The title bar next to the sidebar of the iPad has room for this button. In the narrow bar, the
    // menu "…" has these items, so the name of the session has more room.
    private var imageMenu: some View {
        Steady(for: ObjectIdentifier(controls)) { _ in
            Menu {
                AddImageItems(choose: controls.chooseImage)
            } label: {
                PadBarIcon(icon: .imagePlus)
            }
        }
        .tint(.primary)
        .disabled(!portal.isConnected || !runs)
        .accessibilityLabel("Add image")
    }

    private var menu: some View {
        Steady(for: SessionMenuValue(of: session, in: portal, showsSmallerText: controls.showsSmallerText, canOpenAWindow: supportsMultipleWindows, isNextToTheSidebar: isNextToTheSidebar)) { value in
            Menu {
                items(of: value)
            } label: {
                if value.isNextToTheSidebar {
                    PadBarIcon(icon: .ellipsis)
                } else {
                    // See the menu "More" of the list of sessions for the reason of the color in the bar
                    // of iOS.
                    Label("Session", icon: .ellipsis, size: 18)
                        .foregroundStyle(Color.primary)
                }
            }
        }
        .tint(.primary)
        .disabled(session == nil)
        .accessibilityLabel("Session")
    }

    // Without a connection the button stays at full strength. Only the items that need Haven
    // are off. An ended session can only move.
    //
    // The session of a different person has only the text size and the new window.
    @ViewBuilder private func items(of value: SessionMenuValue) -> some View {
        if !value.onlyLooks {
            itemsThatChangeTheSession(of: value)
        }
        TextSizeMenu(canChange: { value.canChangeTheTextSize && settings.canChangeTextSize($0) }, change: controls.changeTextSize)
            .disabled(value.isEnded)
        // Only the iPad has more windows. An ended session has no text for a new window.
        if value.canOpenAWindow {
            Button {
                openWindow(value: SessionWindow(route))
            } label: {
                Label("Open in new window", icon: .appWindow, size: 19)
            }
            .disabled(value.isEnded)
        }
        if !value.shared.rows.isEmpty {
            StopSharingItems(model: portal, value: value.shared)
        }
        if !value.onlyLooks {
            Section {
                Button(role: .destructive) {
                    asksToEnd = true
                } label: {
                    // iOS makes only the text of an item that is off lighter.
                    Label("End session", icon: .circleX, size: 19, color: value.canChange ? Palette.red : nil)
                }
                .disabled(!value.canChange)
            }
        }
    }

    @ViewBuilder private func itemsThatChangeTheSession(of value: SessionMenuValue) -> some View {
        if !value.isNextToTheSidebar {
            ControlGroup {
                AddImageItems(isARow: true, choose: controls.chooseImage)
            }
            .disabled(!value.canChange)
        }
        Button {
            showsRename = true
        } label: {
            Label("Rename", icon: .pencil, size: 19)
        }
        .disabled(!value.canChange)
        // The projects and the groups of the same Haven, as in the drawing "Session · iPhone
        // · Move menu". The check mark shows where the session is now. The groups have the
        // order of the lists.
        if let place = value.place {
            Menu {
                Picker("Move to", selection: Binding(get: { place }, set: move)) {
                    ForEach(value.moveRows) { row in
                        row.label(size: 19)
                            .tag(row.id)
                    }
                }
                Divider()
                // The sheet "New group" for the project of the session. The session goes into
                // the new group.
                Button {
                    showsNewGroup = true
                } label: {
                    Label {
                        Text("New group…")
                    } icon: {
                        Image.icon(.plus, size: 19, color: Palette.secondaryLabel)
                    }
                }
            } label: {
                Label("Move to", icon: .folderInput, size: 19)
            }
            .disabled(!value.isConnected)
        }
    }

    private func move(to place: MovePlace) {
        if let session {
            portal.move(session, to: place.project, group: place.group)
        }
    }

    // The controls belong to the parts, and this screen holds the parts. So a closure that holds the screen
    // would keep all of them in memory after the session closed.
    private func connectTheControls() {
        controls.sendFiles = { [sender, portal, id] files, paste in
            sender.send(files, for: id, to: portal, paste: paste)
        }
        controls.isSendingFiles = { [sender] in sender.isSending }
        sender.onEnd = { [weak controls] in controls?.filesEnded() }
        controls.onRefusedCamera = { [portal] in
            portal.problem = "Camera access is off for Portal. To allow it, turn on Camera for Portal in Settings."
        }
        controls.openFile = { [opener, portal, id, weak parts] link in
            opener.open(link.path, of: id, in: portal) { file in
                guard let parts else {
                    file.remove()
                    return
                }
                parts.controls.viewerOpens()
                parts.shownFile = ShownFile(file: file, line: link.line, folder: portal.folder(of: file, in: id))
            }
        }
    }

    // After a new connection, the view opens again when the sessions arrive.
    private func openAgainWhenHavenIsReady() {
        if portal.knowsTheSessions {
            openAgain()
        }
    }

    // A terminal in the background opens again when its window comes back.
    private func openAgain() {
        guard runs else {
            return
        }
        guard !controls.isInTheBackground else {
            controls.mustOpenAgainAfterTheReturn()
            return
        }
        controls.opensAgain()
        streamProblem = nil
        hasScreen = true
        // The files are for the terminal that goes away now.
        sender.stop()
        paneNumber += 1
    }

    // The end of the program shows in the panel below the terminal. Each other end leaves the
    // view without a connection while the session continues.
    private func ended(_ end: SessionStream.End) {
        switch end {
        case .programEnded:
            controls.theProgramEnded()
            streamProblem = nil
            return
        case .detached:
            streamProblem = "Another program closed this view of the session. The session is still running."
        case .refused(let reason):
            streamProblem = reason
        case .connectionLost:
            streamProblem = "The connection to this session was lost. The session is still running."
        }
        controls.lostTheSession()
    }
}

private struct KeyboardButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Icon(.keyboard, size: 22)
                .foregroundStyle(.primary)
                .frame(width: 48, height: 48)
                .background(PhonePalette.glass, in: Circle())
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Palette.separator))
                .shadow(color: .black.opacity(0.25), radius: 10, y: 6)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Show the keyboard")
    }
}

private struct StreamProblem: View {
    let reason: String
    let openAgain: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Text(reason)
                .font(.system(size: 15))
                .multilineTextAlignment(.center)
            Button("Open again", action: openAgain)
                .buttonStyle(.borderedProminent)
                .tint(Palette.primaryButton)
                // The text colors of the design also reach the label of this button.
                .foregroundStyle(.white)
        }
        .padding(20)
        .frame(maxWidth: 320)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .padding(24)
    }
}

// The texts of the panel of an ended session, on the iPhone and on the iPad.
extension SessionSummary {
    var endedTitle: String {
        if wasLost {
            return "Haven lost track of this session"
        }
        return endedWithError ? "Session ended with an error" : "Session ended"
    }

    func endedDetail(hasScreen: Bool) -> String {
        let program = kindName
        let screen = hasScreen ? " The last screen stays visible." : ""
        if wasLost {
            return "Haven didn't see \(program) end, for example because the Mac restarted."
        }
        if let code = exitCode, endedWithError {
            return "\(program) stopped with exit code \(code).\(screen)"
        }
        if let signal = exitSignal, endedWithError {
            return "\(program) stopped with signal \(signal).\(screen)"
        }
        return "\(program) stopped.\(screen)"
    }
}

private struct EndedPanel: View {
    let session: SessionSummary
    let hasScreen: Bool
    let close: () -> Void
    let continueSession: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                StateIcon(session: session)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.endedTitle)
                        .font(.system(size: 17, weight: .semibold))
                    Text(session.endedDetail(hasScreen: hasScreen))
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 10) {
                Button(action: close) {
                    Text("Close")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(Palette.neutralFill, in: Capsule())
                }
                .buttonStyle(.plain)
                if session.canContinue == true {
                    Button(action: continueSession) {
                        Text("Continue session")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .background(Palette.primaryButton, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 8)
        .background(Palette.listBackground)
    }
}

struct RenameSessionSheet: View {
    @Environment(\.dismiss) private var dismiss
    let portal: PortalModel
    let session: SessionSummary
    @State private var name: String
    @State private var programCanChangeTheName: Bool
    @FocusState private var nameHasFocus: Bool

    init(portal: PortalModel, session: SessionSummary) {
        self.portal = portal
        self.session = session
        _name = State(initialValue: session.displayName)
        _programCanChangeTheName = State(initialValue: session.programCanChangeTheName)
        #if DEBUG
        if DebugLaunch.question == "rename-empty" {
            _name = State(initialValue: "")
            _programCanChangeTheName = State(initialValue: false)
        }
        #endif
    }

    private var canSave: Bool {
        programCanChangeTheName || !name.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func save() {
        guard canSave else {
            return
        }
        portal.rename(session, to: name, programCanChangeTheName: programCanChangeTheName)
        dismiss()
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    ListCard(radius: 14) {
                        TextField("Name", text: $name)
                            .font(.system(size: 17))
                            .focused($nameHasFocus)
                            .submitLabel(.done)
                            .onSubmit(save)
                            .padding(.horizontal, 16)
                            .frame(height: 50)
                            .onChange(of: name) {
                                programCanChangeTheName = false
                            }
                    }
                    ListCard(radius: 14) {
                        Toggle("Allow the session to change its name", isOn: $programCanChangeTheName)
                            .font(.system(size: 17))
                            .tint(Palette.green)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)
                    }
                    GroupHint(text: "When this is on, the session can set its own name. Turn it off to keep the name you chose.")
                }
                .padding(16)
            }
            .background(Palette.listBackground)
            .navigationTitle("Rename session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(!canSave)
                        // The text colors of the design take the faded look from a button that is off.
                        .foregroundStyle(canSave ? Palette.label : Palette.tertiaryLabel)
                }
            }
            .onAppear {
                nameHasFocus = true
            }
        }
        .tint(Palette.accent)
        .designTextColors()
        .sheetSize(onTheIPad: CGSize(width: 540, height: 330), heightOnTheIPhone: 380)
    }
}

// What the menu of a session shows.
private struct SessionMenuValue: Equatable {
    let portal: ObjectIdentifier
    let isConnected: Bool
    let isEnded: Bool
    // Nil for a Haven of before the groups, which can move no session.
    let place: MovePlace?
    let moveRows: [MoveRow]
    let canOpenAWindow: Bool
    let isNextToTheSidebar: Bool
    let onlyLooks: Bool
    // The text of a shared session follows the window of the user who shares it.
    let canChangeTheTextSize: Bool
    let shared: SharedWithValue

    init(of session: SessionSummary?, in portal: PortalModel, showsSmallerText: Bool, canOpenAWindow: Bool, isNextToTheSidebar: Bool) {
        canChangeTheTextSize = !portal.onlyLooks || !showsSmallerText
        self.portal = ObjectIdentifier(portal)
        isConnected = portal.isConnected
        isEnded = session?.isEnded == true
        place = portal.knowsGroups ? session.map { MovePlace($0, in: portal) } : nil
        moveRows = portal.moveRows
        self.canOpenAWindow = canOpenAWindow
        self.isNextToTheSidebar = isNextToTheSidebar
        onlyLooks = portal.onlyLooks
        shared = SharedWithValue(session?.id, in: portal)
    }

    var canChange: Bool {
        isConnected && !isEnded
    }
}
