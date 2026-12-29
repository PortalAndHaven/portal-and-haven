import HavenClient
import HavenLink
import SwiftUI

// The screen Overview of the drawings "Home · iPad": the sessions of each Haven in three blocks.
// The search of the sidebar does not change this screen.
struct PadOverview: View {
    // The sessions of a Haven without a connection have this opacity, as in the sidebar.
    static let opacityWithoutConnection = 0.45
    // Two cards next to each other need this width. The upright iPad shows them below each other.
    private static let widthForTwoCards: CGFloat = 640

    @Environment(PhoneModel.self) private var model
    let navigation: PhoneNavigation
    let questions: ListQuestions
    let addHaven: () -> Void
    @State private var width: CGFloat = 0

    private struct Item: Identifiable {
        let haven: PairedHaven
        let portal: PortalModel
        let session: SessionSummary

        var id: SessionRoute {
            SessionRoute(haven: haven.id, session: session.id)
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

    // The shared sessions are the first of "Other sessions", as in the drawing "Home · iPad · Shared with you".
    private var blocks: Blocks {
        var blocks = Blocks()
        let listed = model.listed
        for haven in listed.shared + listed.own {
            guard let portal = model.portals[haven.id] else {
                continue
            }
            let ofThisHaven = portal.snapshot.overviewBlocks
            blocks.needsYou += ofThisHaven.needsYou.map { Item(haven: haven, portal: portal, session: $0) }
            blocks.working += ofThisHaven.working.map { Item(haven: haven, portal: portal, session: $0) }
            blocks.others += ofThisHaven.others.map { Item(haven: haven, portal: portal, session: $0) }
        }
        return blocks
    }

    private var offlineHavens: [PairedHaven] {
        model.ownHavens.filter { model.portals[$0.id]?.isOffline == true }
    }

    // A Haven that connects, or whose sessions did not arrive yet, can still have sessions. So
    // "No sessions" must wait for it.
    private var waitsForSessions: Bool {
        model.portals.values.contains { $0.isConnecting || ($0.isConnected && !$0.knowsTheSessions) }
    }

    private var hasProjects: Bool {
        #if DEBUG
        if DebugLaunch.showsNoProjects {
            return false
        }
        #endif
        return model.ownHavens.contains { model.portals[$0.id]?.snapshot.projects.isEmpty == false }
    }

    var body: some View {
        let blocks = blocks

        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                PadTitle(title: "Overview", subtitle: subtitle(sessions: blocks.count, needingTheUser: blocks.needsYou.count))
                if model.demo != nil {
                    DemoBanner(close: model.closeDemo)
                }
                if !model.havensWithABanner.isEmpty {
                    banners
                }
                if !blocks.needsYou.isEmpty {
                    block("Needs you", count: blocks.needsYou.count, isWarning: true) {
                        cards(blocks.needsYou)
                    }
                }
                if !blocks.working.isEmpty {
                    block("Working", count: blocks.working.count) {
                        rows(blocks.working, showsState: false)
                    }
                }
                if !blocks.others.isEmpty {
                    block("Other sessions", count: blocks.others.count) {
                        rows(blocks.others, showsState: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 12)
            .padding(.leading, width < Self.widthForTwoCards ? 28 : 36)
            .padding(.trailing, width < Self.widthForTwoCards ? 20 : 28)
            .padding(.bottom, 32)
        }
        .refreshable {
            await model.retryNow()
        }
        .overlay {
            if blocks.count == 0 {
                emptyState
            }
        }
        .onGeometryChange(for: CGFloat.self) { screen in
            screen.size.width
        } action: { newWidth in
            width = newWidth
        }
    }

    private var banners: some View {
        VStack(spacing: 10) {
            ForEach(model.havensWithABanner) { haven in
                if let portal = model.portals[haven.id] {
                    PadOfflineBanner(text: portal.offlineText(for: haven.name), retry: portal.retry, hide: hideAlert(of: portal))
                }
            }
        }
    }

    // With one Haven, the sidebar has no row that says "offline". So the user cannot hide its alert.
    private func hideAlert(of portal: PortalModel) -> (() -> Void)? {
        guard model.listed.hasMoreHavens else {
            return nil
        }
        return { portal.hideOfflineAlert() }
    }

    // The drawings "Home · iPad · No projects" and "Home · Mac · No sessions".
    @ViewBuilder private var emptyState: some View {
        if !model.listed.sharingNothing.isEmpty {
            NothingShared(haven: model.nameOfTheHavenThatSharesNothing, isLarge: true, addHaven: addHaven)
                .padding(.bottom, 90)
        } else if waitsForSessions {
            VStack(spacing: 12) {
                Spinner(size: 24)
                Text("Connecting to Haven…")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
            }
        } else if !offlineHavens.isEmpty {
            EmptyView()
        } else if hasProjects {
            PadEmptyState(icon: .squareTerminal, title: "No sessions", text: nil, button: "New session", buttonIcon: .plus, isOn: model.havenForANewSession != nil) {
                questions.newSession = model.havenForANewSession.map { NewSessionRequest(haven: $0) }
            }
        } else {
            PadEmptyState(
                icon: .folder,
                title: "No projects",
                text: "A session needs a project folder. Add a folder on \(model.ownHavens.count == 1 ? model.ownHavens[0].name : "your Mac") as a project.",
                button: "Add project",
                buttonIcon: .folderPlus,
                isOn: model.havenForANewProject != nil
            ) {
                questions.addProject = model.havenForANewProject.map { AddProjectRequest(haven: $0) }
            }
        }
    }

    // "MacBook Pro · 9 sessions · 2 need you", or "2 Havens · ..." with more Havens. A Haven
    // with no connection has the last count that it gave. The line counts what the sidebar shows.
    private func subtitle(sessions: Int, needingTheUser: Int) -> String {
        let listed = model.listed
        let offline = offlineHavens
        guard listed.sharingNothing.isEmpty else {
            return SharingTexts.nothingShared(by: model.nameOfTheHavenThatSharesNothing)
        }
        guard listed.hasMoreHavens else {
            let haven = listed.all.first ?? model.havens.first
            let name = haven?.name ?? ""
            if !offline.isEmpty {
                return "\(name) · offline · \(SessionCount.text(sessions))"
            }
            guard haven.flatMap({ model.portals[$0.id] })?.knowsTheSessions == true else {
                return name
            }
            return "\(name) · \(SessionCount.line(sessions: sessions, needingTheUser: needingTheUser))"
        }
        let havens = "\(listed.all.count) Havens"
        if offline.count == 1 {
            return "\(havens) · \(offline[0].name) is offline"
        }
        if offline.count > 1 {
            return "\(havens) · \(offline.count) are offline"
        }
        guard listed.all.allSatisfy({ model.portals[$0.id]?.knowsTheSessions == true }) else {
            return havens
        }
        return "\(havens) · \(SessionCount.line(sessions: sessions, needingTheUser: needingTheUser))"
    }

    private func place(of item: Item) -> String {
        model.place(of: item.session, in: item.portal, haven: item.haven.name)
    }

    private func block<Content: View>(_ title: String, count: Int, isWarning: Bool = false, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 20, weight: .bold))
                Text("\(count)")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(isWarning ? Color.white : Palette.secondaryLabel)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(isWarning ? Palette.warning : Palette.neutralFill, in: Capsule())
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    // One card has the whole width, as in the drawing "Home · iPad · Two Havens · No projects".
    private func cards(_ items: [Item]) -> some View {
        let columns = items.count == 1 || width < Self.widthForTwoCards ? 1 : 2

        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: columns), alignment: .leading, spacing: columns == 1 ? 12 : 14) {
            ForEach(items) { item in
                Button {
                    navigation.show(item.id)
                } label: {
                    PadCard(place: place(of: item), session: item.session)
                }
                .buttonStyle(.plain)
                .opacity(item.portal.isConnected ? 1 : Self.opacityWithoutConnection)
                .disabled(!item.portal.isConnected)
            }
        }
    }

    private func rows(_ items: [Item], showsState: Bool) -> some View {
        VStack(spacing: 0) {
            ForEach(items) { item in
                if item.id != items.first?.id {
                    RowSeparator(inset: 46)
                }
                Button {
                    navigation.show(item.id)
                } label: {
                    PadSessionRow(session: item.session, detail: detail(of: item, showsState: showsState))
                }
                .buttonStyle(.plain)
                .opacity(item.portal.isConnected ? 1 : Self.opacityWithoutConnection)
            }
        }
        .background(Palette.groupBackground, in: RoundedRectangle(cornerRadius: 14))
    }

    private func detail(of item: Item, showsState: Bool) -> String {
        let place = place(of: item)
        guard showsState else {
            return place
        }
        return place.isEmpty ? item.session.stateLabel : "\(place) · \(item.session.stateLabel)"
    }
}

// The large title of Overview, "Havens" and "Settings", with the line below it.
struct PadTitle: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 30, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

// The iPad has room for the text and the two buttons in one line, as in the drawing "Home · iPad ·
// Two Havens · One offline".
struct PadOfflineBanner: View {
    let text: String
    // Nil for a Haven that refuses this device.
    let retry: (() -> Void)?
    // Nil for a banner that the user cannot hide.
    var hide: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            Icon(.wifiOff, size: 18)
                .foregroundStyle(Palette.warningText)
            Text(text)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Palette.warningText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 32) {
                if let retry {
                    button("Retry now", action: retry)
                }
                if let hide {
                    button("Hide", action: hide)
                }
            }
        }
        .padding(.vertical, 11)
        .padding(.horizontal, 14)
        .background(Palette.warningFill, in: RoundedRectangle(cornerRadius: 14))
    }

    private func button(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Palette.accent)
            .buttonStyle(.plain)
            // The touch area is larger than the text, and the text keeps its place.
            .padding(12)
            .contentShape(Rectangle())
            .padding(-12)
    }
}

// A tool can report no text. The card then has two lines.
private struct PadCard: View {
    let place: String
    let session: SessionSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                StateIcon(session: session)
                Text(place)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.warningText)
                    .lineLimit(1)
            }
            Text(session.displayName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            if let question = session.activityText {
                Text(question)
                    .font(.system(size: 14))
                    .designLineHeight()
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.warningFill, in: RoundedRectangle(cornerRadius: 16))
        .contentShape(RoundedRectangle(cornerRadius: 16))
    }
}

private struct PadSessionRow: View {
    let session: SessionSummary
    let detail: String

    var body: some View {
        HStack(spacing: 12) {
            StateIcon(session: session)
            VStack(alignment: .leading, spacing: 2) {
                Text(session.displayName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(session.stoppedUnexpectedly ? .secondary : .primary)
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Icon(.chevronRight, size: 16)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .contentShape(Rectangle())
    }
}

private struct PadEmptyState: View {
    let icon: ImageResource
    let title: String
    let text: String?
    let button: String
    let buttonIcon: ImageResource
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Icon(icon, size: 32)
                .foregroundStyle(Palette.accent)
                .frame(width: 72, height: 72)
                .background(Palette.selectedRow, in: Circle())
            Text(title)
                .font(.system(size: 22, weight: .bold))
            if let text {
                Text(text)
                    .font(.system(size: 16))
                    .designLineHeight(1.3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            CapsuleButton(title: button, icon: buttonIcon, action: action)
                .disabled(!isOn)
                .padding(.top, 8)
        }
        .frame(maxWidth: 340)
    }
}
