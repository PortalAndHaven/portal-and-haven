import HavenClient
import HavenCore
import HavenLink
import SwiftUI

struct SessionDetail: View {
    @Environment(PortalModel.self) private var model
    @Environment(MacModel.self) private var mac
    let session: SessionSummary

    // A session that ended before this view opened has no screen. Haven does not keep the text of
    // a terminal.
    @State private var hasScreen: Bool
    // One more for each new terminal view of the session. A new view connects again.
    @State private var paneNumber = 0
    // Why the terminal view has no connection, while the session still runs.
    @State private var streamProblem: String?
    // True after the terminal lost its session. It does not show what the program wrote after that.
    @State private var isBehind = false
    // The files on their way to a Haven on a different Mac.
    @State private var sender = FileSender()
    // A file on its way from a Haven on a different Mac.
    @State private var opener = FileOpener()

    init(session: SessionSummary) {
        self.session = session
        _hasScreen = State(initialValue: !session.isEnded)
    }

    var body: some View {
        VStack(spacing: 0) {
            DetailToolbar(title: session.displayName, subtitle: place) {
                if !model.isConnected {
                    HStack(spacing: 6) {
                        Icon(.wifiOff, size: 14)
                        Text("Offline")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(Palette.secondaryLabel)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Palette.neutralFill, in: Capsule())
                } else if model.onlyLooks {
                    SharingBadge(kind: .viewOnly)
                } else {
                    if model.isShared(session.id) {
                        SharedMenu(session: session)
                    }
                    StateBadge(session: session)
                }

                Menu {
                    SessionMenuItems(session: session)
                } label: {
                    // The icon has the name of the menu. Without it VoiceOver does not get the menu.
                    Icon(.ellipsis, size: 15, label: "Session")
                        .foregroundStyle(Palette.label)
                        .frame(width: 26, height: 26)
                        .background(Palette.neutralFill, in: Circle())
                        .contentShape(Circle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Session")
            }

            if !model.isConnected {
                ConnectionBanner(text: connectionProblem)
            }

            if session.isEnded {
                EndedPanel(session: session, hasScreen: hasScreen && !isBehind)
                    .padding(.top, 8)
            }

            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(.black)
                if hasScreen, model.hasTheRulesForATerminal {
                    TerminalPane(
                        session: session.id,
                        route: model.route,
                        onlyLooks: model.onlyLooks,
                        configFile: model.engineConfig,
                        textSize: model.textSize,
                        textSizeRequest: model.textSizeRequest,
                        find: mac.find,
                        onSize: { model.lastTerminalSize = $0 },
                        onTextSize: { model.terminalReported($0) },
                        onSmallerText: { model.showsSmallerText = $0 },
                        onEnd: ended,
                        sendFiles: sendFiles,
                        openFile: open
                    )
                    .id(paneNumber)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                if !model.isConnected {
                    Color.black.opacity(model.hidesTheTextOfHaven ? 1 : 0.5)
                        .allowsHitTesting(model.hidesTheTextOfHaven)
                }
                if let streamProblem, !session.isEnded, model.isConnected {
                    StreamProblem(reason: streamProblem) {
                        openAgain()
                    }
                }
            }
            .overlay(alignment: .topTrailing) {
                if mac.find.session == session.id {
                    FindBox(find: mac.find)
                        .padding(FindBox.margin)
                }
            }
            .overlay(alignment: .bottom) {
                if let note = sender.note ?? opener.note {
                    SendingNote(text: note)
                        .padding(.bottom, 16)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .padding(.top, session.isEnded ? 8 : 0)
            // After a lost connection to Haven, and with a new config for the engine, the view
            // connects again. The last screen of an ended session stays.
            .onChange(of: model.connectionCount) {
                openAgain()
            }
            .onChange(of: model.engineConfigCount) {
                openAgain()
            }
            // The view opens again when the sessions of the new connection arrive. Until then,
            // the message of the old view must not show.
            .onChange(of: model.isConnected) { _, isConnected in
                if isConnected {
                    streamProblem = nil
                }
            }
        }
        .navigationTitle(session.displayName)
        .onDisappear {
            mac.find.sessionLeft(session.id)
            sender.stop()
            opener.stop()
        }
    }

    // A file of this Mac opens itself, and never as a copy: the user can change it. A different Mac
    // gives a copy. A change there would be lost, so the copy is read-only.
    //
    // A different person shares only the screen of their session, and no files.
    private func open(_ link: FileLink) {
        guard !model.onlyLooks else {
            return
        }
        guard model.route.leadsToADifferentMac else {
            model.run { [model, session] in
                let path = if let path = link.fullPath(home: NSHomeDirectory()) {
                    path
                } else {
                    try await model.connection.fullPath(of: link.path, in: session.id)
                }
                try FileInItsApp.open(path, line: link.line, isACopy: false)
            }
            return
        }
        opener.open(link.path, of: session.id, in: model) { [model] file in
            file.makeReadOnly()
            do {
                try FileInItsApp.open(file.url.path(percentEncoded: false), line: link.line, isACopy: true)
            } catch {
                model.problem = error.localizedDescription
            }
        }
    }

    // Nil for a Haven on this Mac of before the files. Portal then keeps an image itself. The terminal of
    // a different person takes no file at all: see `onlyLooks` of the view.
    private var sendFiles: TerminalPane.SendFiles? {
        guard !model.onlyLooks, model.route.leadsToADifferentMac || model.takesFiles else {
            return nil
        }
        return { [session] files, paste in
            sender.send(files, for: session.id, to: model, paste: paste)
        }
    }

    // A Haven that refuses Portal gives its reason, for example after the user removed Portal on
    // this Mac in Haven. The user must see that reason, also above a session.
    // "Mac mini › Acme Booking API" with more Havens, as in the drawing "Session · Mac · Two
    // Havens". With one Haven only the project. A session in a group ends with its group.
    private var place: String {
        guard !model.onlyLooks else {
            return SharingTexts.shared(by: mac.slot(of: model).map(mac.name) ?? model.havenName)
        }
        let project = model.path(of: session)
        guard mac.hasMoreHavens, let slot = mac.slot(of: model) else {
            return project
        }
        return "\(mac.name(of: slot)) › \(project)"
    }

    private var connectionProblem: String {
        if case .refused(let reason) = model.status {
            return "\(reason) Trying again every \(model.connection.retrySeconds) seconds."
        }
        return "Lost the connection to \(model.havenName). Trying again every \(model.connection.retrySeconds) seconds."
    }

    private func openAgain() {
        guard !session.isEnded else {
            return
        }
        streamProblem = nil
        isBehind = false
        // The files are for the terminal that goes away now.
        sender.stop()
        paneNumber += 1
    }

    // The end of the program shows in the panel above the terminal. Each other end leaves the view
    // without a connection while the session continues.
    private func ended(_ end: SessionStream.End) {
        switch end {
        case .programEnded:
            streamProblem = nil
            return
        case .detached:
            streamProblem = "Another program closed this view of the session. The session is still running."
        case .refused(let reason):
            streamProblem = reason
        case .connectionLost:
            streamProblem = "The connection to this session was lost. The session is still running."
        }
        isBehind = true
    }
}

// The label "Shared" with its menu, as in the drawing "Session · Mac · Shared · Menu". The first lines
// tell who can look and until when.
private struct SharedMenu: View {
    @Environment(PortalModel.self) private var model
    let session: SessionSummary

    private struct Value: Equatable {
        let shared: SharedWithValue
        let canShare: Bool
    }

    var body: some View {
        Steady(for: Value(shared: SharedWithValue(session.id, in: model), canShare: model.canShare(session))) { value in
            Menu {
                ForEach(value.shared.rows) { row in
                    Text(row.isLooking ? "\(row.name) · Looking now" : row.name)
                    Text(row.end.prefix(1).uppercased() + row.end.dropFirst())
                }
                Divider()
                if value.canShare {
                    // The name can change after `Steady` made this item.
                    Button("Share with somebody else…") { model.sheet = .shareSession(model.snapshot.session(session.id) ?? session) }
                }
                StopSharingItems(model: model, value: value.shared)
            } label: {
                SharingBadge(kind: .shared)
                    .contentShape(Capsule())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Shared")
        }
    }
}

private struct StreamProblem: View {
    let reason: String
    let openAgain: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Text(reason)
                .multilineTextAlignment(.center)
            Button("Open again", action: openAgain)
                .buttonStyle(.borderedProminent)
        }
        .padding(20)
        .frame(maxWidth: 420)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct ConnectionBanner: View {
    let text: String

    var body: some View {
        HStack(spacing: 10) {
            Icon(.wifiOff, size: 15)
            Text(text)
                .font(.system(size: 12, weight: .medium))
            Spacer()
        }
        .foregroundStyle(Palette.warningText)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Palette.warningFill, in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct EndedPanel: View {
    @Environment(PortalModel.self) private var model
    let session: SessionSummary
    let hasScreen: Bool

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
        HStack(spacing: 12) {
            StateIcon(session: session)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 10) {
                if !model.onlyLooks {
                    Button("Close") {
                        model.close(session)
                    }
                    .buttonStyle(PortalButtonStyle(kind: .neutral))
                }
                if session.canContinue == true, !model.onlyLooks {
                    Button("Continue session") {
                        model.continueSession(session)
                    }
                    .buttonStyle(PortalButtonStyle(kind: .main, isInThePanel: true))
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(session.stoppedUnexpectedly ? Palette.redFill : Palette.neutralFill, in: RoundedRectangle(cornerRadius: 10))
    }
}

struct EmptyDetail: View {
    @Environment(MacModel.self) private var mac
    @Environment(PortalModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            DetailToolbar(title: model.havenName, subtitle: sessionCount) {}

            VStack(spacing: 12) {
                state
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 60)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle(model.havenName)
    }

    // "9 sessions · 2 need you", as in the drawing "Home · Mac · No session chosen".
    private var sessionCount: String? {
        guard model.knowsTheSessions else {
            return nil
        }
        guard !model.sharesNothingWithThisUser else {
            return SharingTexts.nothingShared(by: nil)
        }
        return SessionCount.line(
            sessions: model.snapshot.sidebarSessions().count,
            needingTheUser: model.countOfSessionsThatNeedTheUser
        )
    }

    @ViewBuilder private var state: some View {
        switch model.status {
        case .connecting:
            Spinner(size: 24)
            Text("Connecting to Haven…")
                .foregroundStyle(.secondary)
        case .offline(let reason), .refused(let reason):
            Icon(.wifiOff, size: 32)
                .foregroundStyle(.secondary)
            Text("No connection to Haven")
                .font(.headline)
            Text("\(reason) Trying again every \(model.connection.retrySeconds) seconds.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
        case .connected where model.sharesNothingWithThisUser:
            NothingShared(haven: model.havenName, addHaven: mac.ownSlots.isEmpty ? { mac.addsAHaven = true } : nil)
        case .connected where model.onlyLooks:
            Text("Choose a session to look at it.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        case .connected:
            Text("Choose a session, or start a new one.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            NewSessionButton(slot: mac.slot(of: model))
        }
    }
}
