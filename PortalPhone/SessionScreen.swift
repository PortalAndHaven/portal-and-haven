import HavenClient
import HavenCore
import HavenLink
import SwiftUI
import UIKit

struct SessionScreen: View {
    @Environment(PhoneModel.self) private var model
    @Environment(PhoneSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isOnItsSide) private var isOnItsSide
    @Environment(\.sideSafeArea) private var sideSafeArea
    let portal: PortalModel
    let id: SessionID
    // Shows the session that continues this ended session, in the place of this screen.
    let showContinued: (SessionID) -> Void

    @State private var controls = TerminalControls()
    // The images and the files on their way to the Haven of the session.
    @State private var sender = FileSender()
    @State private var opener = FileOpener()
    @State private var shownFile: ShownFile?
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

    init(portal: PortalModel, id: SessionID, showContinued: @escaping (SessionID) -> Void) {
        self.portal = portal
        self.id = id
        self.showContinued = showContinued
        let session = portal.snapshot.session(id)
        _lastKnown = State(initialValue: session)
        _wasListed = State(initialValue: portal.snapshot.listsSession(id))
        _hasScreen = State(initialValue: session?.isEnded != true)
    }

    private var session: SessionSummary? {
        portal.snapshot.session(id) ?? lastKnown
    }

    // A new session can show here before Haven listed it. So a session that Portal does not
    // know yet counts as a session that runs.
    private var runs: Bool {
        session?.isEnded != true
    }

    var body: some View {
        VStack(spacing: 0) {
            if portal.isOffline {
                WarningBanner(
                    text: portal.refusal ?? "Lost the connection to \(portal.havenName). Trying again every \(PhoneModel.retrySeconds) seconds.",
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
                if hasScreen {
                    PhoneTerminal(
                        session: id,
                        route: portal.route,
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
                    Color.black.opacity(0.5)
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
                if hasScreen, !controls.keyboardIsOpen, runs, portal.isConnected {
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
                // Haven then takes the session out of the list. That closes this screen.
                EndedPanel(session: session, hasScreen: hasScreen) {
                    if session.needsClose {
                        portal.close(session)
                    } else {
                        dismiss()
                    }
                } continueSession: {
                    portal.continueSession(session)
                }
            }
        }
        .ignoresSafeArea(.keyboard)
        // The user can read a session for a long time with no touch. The lock screen of Portal
        // hides the session, so the iPhone then goes to sleep as always.
        .keepsTheScreenOn(while: runs && model.isInUse)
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
                imageMenu
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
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
                    showContinued(continued.id)
                } else {
                    dismiss()
                }
            } else if !runs {
                controls.closeKeyboard()
            }
        }
        .onAppear {
            controls.sendFiles = { files, paste in
                sender.send(files, for: id, to: portal, paste: paste)
            }
            controls.onRefusedCamera = {
                portal.problem = "Camera access is off for Portal. To allow it, turn on Camera for Portal in Settings."
            }
            controls.openFile = { link in
                opener.open(link.path, of: id, in: portal) { file in
                    controls.viewerOpens()
                    shownFile = ShownFile(file: file, line: link.line)
                }
            }
        }
        .onDisappear {
            sender.stop()
            opener.stop()
        }
        .fullScreenCover(item: $shownFile, onDismiss: controls.viewerClosed) { shown in
            FileViewer(shown: shown)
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
            default: break
            }
        }
        #endif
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
                } else if let session {
                    StateIcon(session: session)
                }
                Text(stateLine)
                    .font(.system(size: 12))
                    .lineLimit(1)
            }
            .foregroundStyle(Palette.secondaryLabel)
        }
        // In one row the bar of iOS gives this view less width than it needs. The state is then
        // cut off. So the view takes its own width. The room between the two buttons is its
        // maximum.
        .frame(maxWidth: isOnItsSide ? max(widthBetweenTheSafeAreas - Self.roomOfTheBarButtons, 0) : nil)
        .fixedSize(horizontal: isOnItsSide, vertical: false)
    }

    // The design has 602 points for the title on a screen of 852 points, where the safe areas
    // leave 734.
    private static let roomOfTheBarButtons: CGFloat = 132
    // Between the note "Sending image…" and the row of keys, or the home indicator.
    private static let roomBelowTheNote: CGFloat = 14

    // With more than one Haven the line starts with the name of the Haven, as in the design.
    // The icon in front of the line then shows the state.
    private var stateLine: String {
        guard let session else {
            return portal.havenName
        }
        let project = portal.path(of: session)
        if model.havens.count > 1 {
            return project.isEmpty ? portal.havenName : "\(portal.havenName) › \(project)"
        }
        let state = portal.isOffline ? "Offline" : session.stateLabel
        return project.isEmpty ? state : "\(project) · \(state)"
    }

    private var imageMenu: some View {
        Menu {
            AddImageItems(choose: controls.chooseImage)
        } label: {
            // See the menu "More" of the list of sessions for the reason of these two colors.
            Label("Add image", icon: .imagePlus, size: 18)
                .foregroundStyle(Color.primary)
        }
        .tint(.primary)
        .disabled(!portal.isConnected || !runs)
        .accessibilityLabel("Add image")
    }

    // Without a connection the button stays at full strength. Only the items that need Haven
    // are off. An ended session can only move.
    private var menu: some View {
        Menu {
            Button {
                showsRename = true
            } label: {
                Label("Rename", icon: .pencil, size: 19)
            }
            .disabled(!portal.isConnected || isEnded)
            // The projects and the groups of the same Haven, as in the drawing "Session · iPhone
            // · Move menu". The check mark shows where the session is now. The groups have the
            // order of the lists.
            if portal.knowsGroups, let session {
                Menu {
                    Picker("Move to", selection: Binding(get: { MovePlace(session, in: portal) }, set: { portal.move(session, to: $0.project, group: $0.group) })) {
                        ForEach(portal.snapshot.projects) { project in
                            Label {
                                Text(project.name)
                            } icon: {
                                Image.icon(project.isHomeFolder ? .house : .folder, size: 19, color: Palette.accent)
                            }
                            .tag(MovePlace(project: project.id, group: nil))
                            ForEach(portal.snapshot.groups(of: project.id)) { group in
                                Label {
                                    Text(group.name)
                                } icon: {
                                    Image.icon(.layers, size: 19, color: Palette.secondaryLabel)
                                }
                                .tag(MovePlace(project: project.id, group: group.id))
                            }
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
                .disabled(!portal.isConnected)
            }
            Menu {
                Button {
                    controls.changeTextSize(.larger)
                } label: {
                    Label("Larger", icon: .aArrowUp, size: 19)
                }
                .disabled(!settings.canChangeTextSize(.larger))
                Button {
                    controls.changeTextSize(.smaller)
                } label: {
                    Label("Smaller", icon: .aArrowDown, size: 19)
                }
                .disabled(!settings.canChangeTextSize(.smaller))
                Button {
                    controls.changeTextSize(.reset)
                } label: {
                    Label("Reset text size", icon: .rotateCcw, size: 19)
                }
                .disabled(!settings.canChangeTextSize(.reset))
            } label: {
                Label("Text size", icon: .aLargeSmall, size: 19)
            }
            .disabled(isEnded)
            Divider()
            Button(role: .destructive) {
                asksToEnd = true
            } label: {
                Label("End session", icon: .circleX, size: 19)
            }
            .disabled(!portal.isConnected || isEnded)
        } label: {
            // See the menu "More" of the list of sessions for the reason of these two colors.
            Label("Session", icon: .ellipsis, size: 18)
                .foregroundStyle(Color.primary)
        }
        .tint(.primary)
        .disabled(session == nil)
        .accessibilityLabel("Session")
    }

    private var isEnded: Bool {
        session?.isEnded == true
    }

    private func openAgain() {
        guard runs else {
            return
        }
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
            streamProblem = nil
        case .detached:
            streamProblem = "Another program closed this view of the session. The session is still running."
        case .refused(let reason):
            streamProblem = reason
        case .connectionLost:
            streamProblem = "The connection to this session was lost. The session is still running."
        }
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

private struct EndedPanel: View {
    let session: SessionSummary
    let hasScreen: Bool
    let close: () -> Void
    let continueSession: () -> Void

    private var title: String {
        if session.wasLost {
            return "Haven lost track of this session"
        }
        return session.endedWithError ? "Session ended with an error" : "Session ended"
    }

    private var detail: String {
        let program = session.kindName
        let screen = hasScreen ? " The last screen stays visible." : ""
        if session.wasLost {
            return "Haven didn't see \(program) end, for example because the Mac restarted."
        }
        if let code = session.exitCode, session.endedWithError {
            return "\(program) stopped with exit code \(code).\(screen)"
        }
        if let signal = session.exitSignal, session.endedWithError {
            return "\(program) stopped with signal \(signal).\(screen)"
        }
        return "\(program) stopped.\(screen)"
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                StateIcon(session: session)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 17, weight: .semibold))
                    Text(detail)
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
        .presentationDetents([.height(380)])
        .presentationDragIndicator(.visible)
    }
}
