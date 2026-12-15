import AppKit
import HavenClient
import HavenCore
import HavenLink
import SwiftUI

// The design "Menu bar · Mac" shows a count next to the icon only when a session needs the user.
struct MenuBarLabel: View {
    @Environment(PortalModel.self) private var model

    var body: some View {
        let count = model.knowsTheSessions ? model.snapshot.sessionsThatNeedTheUser.count : 0

        if count > 0 {
            Label {
                Text("\(count)")
            } icon: {
                Image("MenuBarIcon")
            }
            .labelStyle(.titleAndIcon)
            .accessibilityLabel("\(HavenVariant.current.portalName), \(count == 1 ? "1 session needs you" : "\(count) sessions need you")")
        } else {
            Image("MenuBarIcon")
                .accessibilityLabel(HavenVariant.current.portalName)
        }
    }
}

// The panel of the design "Menu bar · Mac".
struct MenuBarPanel: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @Environment(PortalModel.self) private var model
    @Environment(MacModel.self) private var mac
    @State private var listHeight: CGFloat = 0
    @State private var window: NSWindow?

    // Above this height the list scrolls: eight sessions.
    private static let tallestList: CGFloat = 352

    var body: some View {
        VStack(spacing: 0) {
            if model.knowsTheSessions {
                sessions
                PanelDivider()
                Text("\(SessionCount.text(model.snapshot.sidebarSessions().count)) on \(model.havenName)")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 2)
            } else {
                connection
            }

            PanelDivider()

            PanelItem(title: "Open Portal", key: "⌘O") {
                showPortal()
            }
            .keyboardShortcut("o")
            PanelItem(title: "Settings…", key: "⌘,") {
                show(window: SettingsWindow.id)
            }
            .keyboardShortcut(",")
            PanelItem(title: "Quit Portal", key: "⌘Q") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }
        .padding(6)
        .frame(width: 320)
        .background(Palette.windowBackground)
        .background(WindowReader(window: $window))
        .designTextColors()
    }

    @ViewBuilder private var sessions: some View {
        let waiting = model.snapshot.sessionsThatNeedTheUser

        if waiting.isEmpty {
            PanelState(text: "No session needs you") {
                Icon(.circleCheck, size: 16)
                    .foregroundStyle(Palette.green)
            }
        } else {
            Text("Needs you")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.top, 6)
                .padding(.bottom, 4)

            ScrollView {
                VStack(spacing: 0) {
                    ForEach(waiting) { session in
                        PanelSessionRow(session: session, project: model.projectName(of: session)) {
                            mac.show(session.id, in: .thisMac)
                            showPortal()
                        }
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
            }
            .frame(height: min(listHeight, Self.tallestList))
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    // Without a connection Portal does not know the sessions. So the panel shows no list and no
    // count then.
    @ViewBuilder private var connection: some View {
        switch model.status {
        case .offline, .refused:
            PanelState(text: "No connection to Haven") {
                Icon(.wifiOff, size: 16)
                    .foregroundStyle(Palette.warning)
            }
        case .connecting, .connected:
            PanelState(text: "Connecting to Haven…") {
                Spinner(size: 16)
            }
        }
    }

    private func showPortal() {
        show(window: PortalApp.mainWindow)
    }

    // macOS closes the panel only after a click outside it. A click in the panel that shows a
    // window of Portal is no such click. So the panel closes itself then, as a menu does.
    private func show(window id: String) {
        NSApplication.shared.activate()
        openWindow(id: id)
        dismiss()

        DispatchQueue.main.async {
            if let window, window.isVisible {
                window.close()
            }
        }
    }
}

private struct PanelState<Mark: View>: View {
    let text: String
    @ViewBuilder var mark: Mark

    var body: some View {
        HStack(spacing: 8) {
            mark
            Text(text)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(height: 40)
        .accessibilityElement(children: .combine)
    }
}

private struct PanelDivider: View {
    var body: some View {
        Palette.separator
            .frame(height: 1)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
    }
}

// The panel is no menu of macOS. So a row shows by itself that the pointer is above it, as an
// item of a menu does.
private struct PanelRowStyle: ButtonStyle {
    let radius: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        PanelRow(radius: radius, isPressed: configuration.isPressed) {
            configuration.label
        }
    }
}

// A button style keeps no state. So the row with the pointer is a view of its own.
private struct PanelRow<Label: View>: View {
    let radius: CGFloat
    let isPressed: Bool
    @ViewBuilder var label: Label
    @State private var hasPointer = false

    var body: some View {
        label
            .background(hasPointer || isPressed ? Palette.neutralFill : .clear, in: .rect(cornerRadius: radius))
            .contentShape(.rect(cornerRadius: radius))
            .onHover { hasPointer = $0 }
    }
}

private struct PanelSessionRow: View {
    let session: SessionSummary
    let project: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                StateIcon(session: session)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.displayName)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                    Text(project)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Icon(.chevronRight, size: 13)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .frame(height: 44)
        }
        .buttonStyle(PanelRowStyle(radius: 6))
        .accessibilityElement(children: .combine)
    }
}

private struct PanelItem: View {
    let title: String
    let key: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 13))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(key)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 10)
            .frame(height: 24)
        }
        .buttonStyle(PanelRowStyle(radius: 5))
    }
}
