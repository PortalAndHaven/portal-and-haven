import HavenClient
import HavenLink
import SwiftUI

struct SessionDetail: View {
    @Environment(PortalModel.self) private var model
    let session: SessionSummary

    // A session that ended before this view opened has no screen. Haven does not keep the text of
    // a terminal.
    @State private var hasScreen: Bool
    // One more for each new terminal view of the session. A new view connects again.
    @State private var paneNumber = 0
    // Why the terminal view has no connection, while the session still runs.
    @State private var streamProblem: String?

    init(session: SessionSummary) {
        self.session = session
        _hasScreen = State(initialValue: !session.isEnded)
    }

    var body: some View {
        VStack(spacing: 0) {
            if !model.isConnected {
                ConnectionBanner(havenName: model.havenName)
            }

            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(.black)
                if hasScreen {
                    TerminalPane(
                        session: session.id,
                        configFile: model.engineConfig,
                        textSize: model.textSize,
                        onSize: { model.lastTerminalSize = $0 },
                        onTextSize: { model.terminalReported($0) },
                        onEnd: ended
                    )
                    .id(paneNumber)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                if !model.isConnected {
                    Color.black.opacity(0.5)
                        .allowsHitTesting(false)
                }
                if let streamProblem, !session.isEnded, model.isConnected {
                    StreamProblem(reason: streamProblem) {
                        openAgain()
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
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

            if session.isEnded {
                EndedPanel(session: session, hasScreen: hasScreen)
                    .padding(.top, 8)
            }
        }
        .padding(.top, session.isEnded ? 8 : 0)
        .padding([.horizontal, .bottom], 8)
        .navigationTitle(session.displayName)
        .navigationSubtitle(model.projectName(of: session))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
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
                } else {
                    StateBadge(session: session)
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    SessionMenuItems(session: session)
                } label: {
                    Label {
                        Text("Session")
                    } icon: {
                        Icon(.ellipsis, size: 15)
                    }
                }
                .menuIndicator(.hidden)
                .help("Session")
            }
        }
    }

    private func openAgain() {
        guard !session.isEnded else {
            return
        }
        streamProblem = nil
        paneNumber += 1
    }

    // The end of the program shows in the panel below the terminal. Each other end leaves the view
    // without a connection while the session continues.
    private func ended(_ end: SessionStream.End) {
        switch end {
        case .programEnded:
            streamProblem = nil
        case .detached:
            streamProblem = "Another program closed this view of the session. The session continues."
        case .refused(let reason):
            streamProblem = reason
        case .connectionLost:
            streamProblem = "The connection to the session closed. The session continues."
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
    let havenName: String

    var body: some View {
        HStack(spacing: 10) {
            Icon(.wifiOff, size: 15)
            Text("Portal lost the connection to \(havenName). It tries again every 2 seconds.")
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
            return "Haven lost this session"
        }
        return session.endedWithError ? "Session ended with an error" : "Session ended"
    }

    private var detail: String {
        let program = session.programName
        let screen = hasScreen ? " The last screen stays visible." : ""
        if session.wasLost {
            return "Haven did not see the end of \(program), for example because the Mac restarted.\(screen)"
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
            Button("Close") {
                model.close(session)
            }
            .buttonStyle(PortalButtonStyle(kind: .neutral))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(session.stoppedUnexpectedly ? Palette.redFill : Palette.neutralFill, in: RoundedRectangle(cornerRadius: 10))
    }
}

struct EmptyDetail: View {
    @Environment(PortalModel.self) private var model

    var body: some View {
        VStack(spacing: 12) {
            switch model.status {
            case .connecting:
                Spinner(size: 24)
                Text("Portal connects to Haven.")
                    .foregroundStyle(.secondary)
            case .offline(let reason), .refused(let reason):
                Icon(.wifiOff, size: 32)
                    .foregroundStyle(.secondary)
                Text("Portal has no connection to Haven.")
                    .font(.headline)
                Text("\(reason) Portal tries again every 2 seconds.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            case .connected:
                Text("Choose a session, or start a new one.")
                    .foregroundStyle(.secondary)
                Button("New session…") {
                    model.sheet = .newSession(project: nil)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(model.havenName)
    }
}
