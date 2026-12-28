import AppKit
import HavenClient
import HavenCore
import HavenLink
import SwiftUI

// The design "Menu bar · Mac" shows a count next to the icon only when a session needs the user.
// With more Havens it counts only the Havens with a connection, as in the drawing "Menu bar ·
// Mac · Two Havens · One offline": the last state of an offline Haven can be old.
struct MenuBarLabel: View {
    @Environment(MacModel.self) private var mac

    var body: some View {
        let count = mac.slots.reduce(0) { count, slot in
            guard let portal = mac.portal(slot), portal.knowsTheSessions else {
                return count
            }
            return count + portal.countOfSessionsThatNeedTheUser
        }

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

// The panel of the designs "Menu bar · Mac", "· Locked", "· Two Havens" and "· Two Havens · One offline".
struct MenuBarPanel: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @Environment(MacModel.self) private var mac
    @State private var listHeight: CGFloat = 0
    @State private var window: NSWindow?

    // Above this height the list scrolls: eight sessions.
    private static let tallestList: CGFloat = 352

    // A waiting session with its Haven.
    private struct Waiting: Identifiable {
        let slot: HavenSlot
        let portal: PortalModel
        let session: SessionSummary

        var id: String {
            "\(slot.key)-\(session.id)"
        }
    }

    // A shared session never needs the user. So the Haven of a different person has no line, unless this user
    // has no Haven of their own.
    private var portals: [(slot: HavenSlot, portal: PortalModel)] {
        let own = mac.ownSlots
        return (own.isEmpty ? mac.slots : own).compactMap { slot in mac.portal(slot).map { (slot, $0) } }
    }

    // With one Haven only a Haven that gave its sessions shows them. With more Havens an
    // offline Haven also shows its last waiting sessions, dimmed, as in the Overview.
    private var waiting: [Waiting] {
        portals.flatMap { slot, portal -> [Waiting] in
            guard portal.knowsTheSessions || (mac.hasMoreHavens && portal.isOffline) else {
                return []
            }
            return portal.snapshot.sessionsThatNeedTheUser.map { Waiting(slot: slot, portal: portal, session: $0) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if mac.lock.isLocked {
                locked
            } else if portals.contains(where: { $0.portal.knowsTheSessions }) {
                sessions
                PanelDivider()
                ForEach(portals, id: \.slot) { slot, portal in
                    HavenLine(name: mac.name(of: slot), portal: portal, appThatNeedsAnUpdate: mac.appThatNeedsAnUpdate(toReach: slot))
                }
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
        .looksForAnOlderApp(while: mac.local.isOffline)
        .designTextColors()
    }

    // A person at the open Mac of the user must not read the names of the sessions here.
    @ViewBuilder private var locked: some View {
        PanelState(text: "Portal is locked") {
            Icon(.lock, size: 16)
                .foregroundStyle(.secondary)
        }
        PanelDivider()
        PanelInfo {
            Text("Unlock Portal to see your sessions.")
        }
    }

    @ViewBuilder private var sessions: some View {
        let waiting = waiting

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
                    ForEach(waiting) { item in
                        PanelSessionRow(session: item.session, place: mac.place(of: item.session, in: item.slot)) {
                            mac.show(item.session.id, in: item.slot)
                            showPortal()
                        }
                        .opacity(item.portal.isConnected ? 1 : OverviewScreen.opacityWithoutConnection)
                        .disabled(!item.portal.isConnected)
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
            }
            .frame(height: min(listHeight, Self.tallestList))
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    // Without a connection Portal does not know the sessions. So the panel shows no list and no
    // count then. With more Havens this is the state of each Haven: while one of them connects
    // the panel waits for it, and with each one offline it has no connection.
    @ViewBuilder private var connection: some View {
        if portals.count == 1, let app = portals.first.flatMap({ mac.appThatNeedsAnUpdate(toReach: $0.slot) }) {
            PanelState(text: AppPair.noticeInPortal(for: app).title) {
                Icon(.refreshCw, size: 16)
                    .foregroundStyle(Palette.warning)
            }
        } else if portals.allSatisfy({ $0.portal.isOffline }) {
            PanelState(text: "No connection to Haven") {
                Icon(.wifiOff, size: 16)
                    .foregroundStyle(Palette.warning)
            }
        } else {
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

// "5 sessions on Mac mini", or "MacBook Pro is offline" for a Haven with no connection. A Haven
// that connects has no line until its sessions arrive.
private struct HavenLine: View {
    let name: String
    let portal: PortalModel
    let appThatNeedsAnUpdate: AppPair.App?

    var body: some View {
        if portal.knowsTheSessions {
            PanelInfo {
                Text("\(SessionCount.text(portal.snapshot.sidebarSessions().count)) on \(name)")
            }
        } else if portal.isOffline {
            PanelInfo {
                HStack(spacing: 6) {
                    Icon(appThatNeedsAnUpdate == nil ? .wifiOff : .refreshCw, size: 13)
                        .foregroundStyle(Palette.warning)
                    Text(appThatNeedsAnUpdate.map { AppPair.noticeInPortal(for: $0).title } ?? "\(name) is offline")
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

// A small gray line of the panel.
private struct PanelInfo<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 2)
    }
}

private struct PanelSessionRow: View {
    let session: SessionSummary
    let place: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                StateIcon(session: session)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.displayName)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                    Text(place)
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
