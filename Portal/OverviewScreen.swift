import HavenClient
import HavenCore
import HavenLink
import SwiftUI

// The screen Overview of the drawings "Home · Mac": the sessions of each Haven in three blocks.
// The search of the sidebar does not change this screen.
struct OverviewScreen: View {
    // The sessions of a Haven with no connection have this opacity, as in the sidebar.
    static let opacityWithoutConnection = 0.45

    @Environment(MacModel.self) private var mac
    private let settings = MacSettings.shared

    // One session with its Haven.
    struct Item: Identifiable {
        let slot: HavenSlot
        let portal: PortalModel
        let session: SessionSummary

        var id: String {
            "\(slot.key)-\(session.id)"
        }
    }

    private struct Blocks {
        var needsYou: [Item] = []
        var working: [Item] = []
        var others: [Item] = []

        var count: Int {
            needsYou.count + working.count + others.count
        }
    }

    // The shared sessions are the first of "Other sessions", as in the drawing "Home · Mac · Shared with you".
    private var blocks: Blocks {
        var blocks = Blocks()
        let listed = mac.listed
        for slot in listed.shared + listed.own {
            guard let portal = mac.portal(slot) else {
                continue
            }
            let ofThisHaven = portal.snapshot.overviewBlocks
            blocks.needsYou += ofThisHaven.needsYou.map { Item(slot: slot, portal: portal, session: $0) }
            blocks.working += ofThisHaven.working.map { Item(slot: slot, portal: portal, session: $0) }
            blocks.others += ofThisHaven.others.map { Item(slot: slot, portal: portal, session: $0) }
        }
        return blocks
    }

    // A Haven of a different person that is offline leaves the list, with no alert.
    private var offlineHavens: [HavenSlot] {
        mac.ownSlots.filter { mac.portal($0)?.isOffline == true }
    }

    // With one Haven, the sidebar has no row that says "offline". So the user cannot hide its alert.
    private var havensWithAnAlert: [HavenSlot] {
        offlineHavens.filter { slot in
            !mac.hasMoreHavens || mac.portal(slot)?.hidesOfflineAlert != true || mac.appThatNeedsAnUpdate(toReach: slot) != nil
        }
    }

    // A Haven that connects, or whose sessions did not arrive yet, can still have sessions. So
    // "No sessions" must wait for it.
    private var waitsForSessions: Bool {
        mac.slots.contains { slot in
            guard let portal = mac.portal(slot) else {
                return false
            }
            return portal.isConnecting || (portal.isConnected && !portal.knowsTheSessions)
        }
    }

    var body: some View {
        let blocks = blocks

        VStack(spacing: 0) {
            DetailToolbar(title: "Overview", subtitle: subtitle(sessions: blocks.count, needingTheUser: blocks.needsYou.count)) {}

            if !mac.listed.sharingNothing.isEmpty {
                withoutSessions {
                    NothingShared(haven: mac.nameOfTheHavenThatSharesNothing) { mac.addsAHaven = true }
                }
            } else if blocks.count == 0, waitsForSessions {
                VStack(spacing: 12) {
                    Spinner(size: 24)
                    Text("Connecting to Haven…")
                        .foregroundStyle(.secondary)
                }
                .padding(.bottom, 60)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if blocks.count == 0, havensWithAnAlert.isEmpty {
                withoutSessions {
                    NoSessions()
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        if !settings.knowsAboutCrashReports {
                            CrashReportBox()
                        }
                        if !havensWithAnAlert.isEmpty {
                            VStack(spacing: 8) {
                                ForEach(havensWithAnAlert, id: \.self) { slot in
                                    if let app = mac.appThatNeedsAnUpdate(toReach: slot) {
                                        UpdateBanner(notice: AppPair.noticeInPortal(for: app)) { mac.update(app) }
                                    } else if let portal = mac.portal(slot) {
                                        OfflineBanner(name: mac.name(of: slot), portal: portal, canHide: mac.hasMoreHavens)
                                    }
                                }
                            }
                        }
                        if !blocks.needsYou.isEmpty {
                            NeedsYouBlock(items: blocks.needsYou)
                        }
                        if !blocks.working.isEmpty {
                            SessionTable(title: "Working", items: blocks.working)
                        }
                        if !blocks.others.isEmpty {
                            SessionTable(title: "Other sessions", items: blocks.others)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 8)
                    .padding(.horizontal, 22)
                    .padding(.bottom, 22)
                }
            }
        }
        .navigationTitle("Overview")
    }

    // The box about the crash reports stays at the top, and the content is in the middle below it.
    @ViewBuilder private func withoutSessions(@ViewBuilder content: () -> some View) -> some View {
        if !settings.knowsAboutCrashReports {
            CrashReportBox()
                .padding(.top, 8)
                .padding(.horizontal, 22)
        }
        content()
            .padding(.bottom, 60)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // "MacBook Pro · 9 sessions · 2 need you", or "2 Havens · ..." with more Havens. A Haven
    // with no connection has the last count that it gave. The line counts what the sidebar shows.
    private func subtitle(sessions: Int, needingTheUser: Int) -> String {
        let listed = mac.listed
        let offline = offlineHavens.filter { mac.appThatNeedsAnUpdate(toReach: $0) == nil }
        guard listed.sharingNothing.isEmpty else {
            return SharingTexts.nothingShared(by: mac.nameOfTheHavenThatSharesNothing)
        }
        guard listed.hasMoreHavens else {
            let slot = listed.all.first ?? mac.slots.first ?? .thisMac
            let name = mac.name(of: slot)
            if mac.appThatNeedsAnUpdate(toReach: slot) != nil {
                return sessions == 0 ? name : "\(name) · \(SessionCount.text(sessions))"
            }
            if mac.portal(slot)?.isOffline == true {
                return "\(name) · offline · \(SessionCount.text(sessions))"
            }
            guard mac.portal(slot)?.knowsTheSessions == true else {
                return name
            }
            return "\(name) · \(SessionCount.line(sessions: sessions, needingTheUser: needingTheUser))"
        }
        let havens = "\(listed.all.count) Havens"
        if offline.count == 1, let slot = offline.first {
            return "\(havens) · \(mac.name(of: slot)) is offline"
        }
        if offline.count > 1 {
            return "\(havens) · \(offline.count) are offline"
        }
        guard offline.isEmpty, listed.all.allSatisfy({ mac.portal($0)?.knowsTheSessions == true }) else {
            return havens
        }
        return "\(havens) · \(SessionCount.line(sessions: sessions, needingTheUser: needingTheUser))"
    }
}

// The count next to the title of a block.
private struct CountBadge: View {
    let count: Int
    let isWarning: Bool

    var body: some View {
        Text("\(count)")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(isWarning ? AnyShapeStyle(.white) : AnyShapeStyle(Palette.secondaryLabel))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(isWarning ? Palette.warning : Palette.neutralFill, in: Capsule())
    }
}

private struct BlockHeader: View {
    let title: String
    let count: Int
    var isWarning = false

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            CountBadge(count: count, isWarning: isWarning)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

// The cards of the sessions that need the user. Two cards share a row. One card has the whole
// width, as in the drawing "Home · Mac · Two Havens · One without sessions".
private struct NeedsYouBlock: View {
    @Environment(MacModel.self) private var mac
    let items: [OverviewScreen.Item]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            BlockHeader(title: "Needs you", count: items.count, isWarning: true)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: items.count == 1 ? 1 : 2), alignment: .leading, spacing: 12) {
                ForEach(items) { item in
                    Button {
                        mac.select(item.session.id, in: item.slot)
                    } label: {
                        NeedsYouCard(place: mac.place(of: item.session, in: item.slot), session: item.session)
                    }
                    .buttonStyle(.plain)
                    .opacity(item.portal.isConnected ? 1 : OverviewScreen.opacityWithoutConnection)
                    .disabled(!item.portal.isConnected)
                }
            }
        }
    }
}

// A tool can report no text. The card then has two lines.
private struct NeedsYouCard: View {
    let place: String
    let session: SessionSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                StateIcon(session: session)
                Text(place)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.warningText)
                    .lineLimit(1)
            }
            Text(session.displayName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            if let question = session.activityText {
                Text(question)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.warningFill, in: RoundedRectangle(cornerRadius: 10))
        .contentShape(RoundedRectangle(cornerRadius: 10))
    }
}

// The blocks "Working" and "Other sessions".
private struct SessionTable: View {
    @Environment(MacModel.self) private var mac
    let title: String
    let items: [OverviewScreen.Item]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            BlockHeader(title: title, count: items.count)

            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 {
                        Rectangle()
                            .fill(Palette.separator)
                            .frame(height: 1)
                    }
                    SessionTableRow(place: mac.place(of: item.session, in: item.slot), session: item.session) {
                        mac.select(item.session.id, in: item.slot)
                    }
                    .opacity(item.portal.isConnected ? 1 : OverviewScreen.opacityWithoutConnection)
                }
            }
            .background(Palette.groupBackground, in: RoundedRectangle(cornerRadius: 10))
        }
    }
}

private struct SessionTableRow: View {
    let place: String
    let session: SessionSummary
    let open: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            StateIcon(session: session)
            Text(session.displayName)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(session.isEnded ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                .lineLimit(1)
                .frame(width: 260, alignment: .leading)
            Text(place)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            // In a narrow window the place gets shorter, and the state stays whole.
            Text(session.stateLabel)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
            Icon(.chevronRight, size: 13)
                .foregroundStyle(Palette.tertiaryLabel)
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open() }
    }
}

// The box of the drawing "Home · Mac · Crash reports". Portal shows it until the user clicks "OK". A Mac
// with Haven never shows the first start, which has the same switch.
private struct CrashReportBox: View {
    var body: some View {
        @Bindable var settings = MacSettings.shared

        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(settings.sendsCrashReports ? "Crash reports are on" : "Crash reports are off")
                    .font(.system(size: 12, weight: .semibold))
                Text("A crash report helps to fix a problem. It contains no text from your sessions. You can change this later in Portal's settings.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            SettingsSwitch(label: "Send crash reports", isOn: $settings.sendsCrashReports)
            Button("OK") {
                settings.knowsAboutCrashReports = true
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Palette.accent)
            .buttonStyle(.plain)
        }
        .padding(.vertical, 11)
        .padding(.horizontal, 14)
        .background(Palette.groupBackground, in: RoundedRectangle(cornerRadius: 10))
    }
}

// The bar of the drawing "Home · Mac · Portal needs an update". A new try does not help here, so it has
// no "Retry now", and the user cannot hide it.
private struct UpdateBanner: View {
    let notice: AppPair.Notice
    let action: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Icon(.refreshCw, size: 15)
                .foregroundStyle(Palette.warningText)
            Text(notice.message)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Palette.warningText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Button(notice.button, action: action)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.accent)
                .buttonStyle(.plain)
        }
        .padding(.vertical, 11)
        .padding(.horizontal, 14)
        .background(Palette.warningFill, in: RoundedRectangle(cornerRadius: 10))
    }
}

// "MacBook Pro is offline. Trying again every 2 seconds." A Haven that refuses this Mac gives
// its reason, and a new try then changes nothing.
private struct OfflineBanner: View {
    let name: String
    let portal: PortalModel
    let canHide: Bool

    var body: some View {
        HStack(spacing: 10) {
            Icon(.wifiOff, size: 15)
                .foregroundStyle(Palette.warningText)
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Palette.warningText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            if portal.refusal == nil {
                Button("Retry now") {
                    portal.connection.retryNow()
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.accent)
                .buttonStyle(.plain)
            }
            if canHide {
                Button {
                    portal.hideOfflineAlert()
                } label: {
                    Icon(.x, size: 14)
                        .foregroundStyle(Palette.warningText)
                        // The click area is wider than the icon, and the icon keeps its place.
                        .padding(6)
                        .contentShape(Rectangle())
                        .padding(-6)
                }
                .buttonStyle(.plain)
                .help("Hide")
                .accessibilityLabel("Hide")
            }
        }
        .padding(.vertical, 11)
        .padding(.horizontal, 14)
        .background(Palette.warningFill, in: RoundedRectangle(cornerRadius: 10))
    }

    private var text: String {
        let retry = "Trying again every \(portal.connection.retrySeconds) seconds."
        if let refusal = portal.refusal {
            return "\(refusal) \(retry)"
        }
        return "\(name) is offline. \(retry)"
    }
}

// The drawing "Home · Mac · No sessions".
private struct NoSessions: View {
    @Environment(MacModel.self) private var mac

    var body: some View {
        VStack(spacing: 10) {
            Icon(.squareTerminal, size: 26)
                .foregroundStyle(Palette.accent)
                .frame(width: 56, height: 56)
                .background(Palette.selectedRow, in: Circle())
            Text("No sessions")
                .font(.system(size: 17, weight: .semibold))
            NewSessionButton()
                .padding(.top, 6)
            .disabled(!mac.anyHavenTakesChanges)
        }
    }
}
