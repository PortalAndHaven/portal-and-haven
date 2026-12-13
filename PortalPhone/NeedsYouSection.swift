import HavenClient
import HavenLink
import SwiftUI

// The block "Needs you" of the design "Home · iPhone". The design has one block for all Havens,
// so the cards of each Haven are here.
struct NeedsYouSection: View {
    // A card of a Haven without a connection has this opacity, as its sessions in the list.
    private static let opacityWithoutConnection = 0.45

    @Environment(PhoneModel.self) private var model
    @Environment(\.sideSafeArea) private var sideSafeArea
    let open: (SessionRoute) -> Void

    private struct Waiting: Identifiable {
        let haven: PairedHaven
        let portal: PortalModel
        let session: SessionSummary

        var id: SessionRoute {
            SessionRoute(haven: haven.id, session: session.id)
        }
    }

    private var waiting: [Waiting] {
        model.havens.flatMap { haven -> [Waiting] in
            guard let portal = model.portals[haven.id] else {
                return []
            }
            return portal.snapshot.sessionsThatNeedTheUser.map { Waiting(haven: haven, portal: portal, session: $0) }
        }
    }

    var body: some View {
        let waiting = waiting
        let sidePadding = SideLayout.contentPadding(for: sideSafeArea)

        if !waiting.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("Needs you")
                        .font(.system(size: 20, weight: .bold))
                    Text("\(waiting.count)")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Palette.warning, in: Capsule())
                }
                .opacity(waiting.contains { $0.portal.isConnected } ? 1 : Self.opacityWithoutConnection)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(waiting.count == 1 ? "Needs you, 1 session" : "Needs you, \(waiting.count) sessions")
                .accessibilityAddTraits(.isHeader)

                // The row of cards goes to the two edges of the screen. The first card starts at
                // the padding of the list.
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(waiting) { item in
                            Button {
                                open(item.id)
                            } label: {
                                NeedsYouCard(place: place(of: item), session: item.session)
                            }
                            .buttonStyle(.plain)
                            .opacity(item.portal.isConnected ? 1 : Self.opacityWithoutConnection)
                            .disabled(!item.portal.isConnected)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .contentMargins(.horizontal, sidePadding, for: .scrollContent)
                .scrollIndicators(.hidden)
                .padding(.horizontal, -sidePadding)
            }
        }
    }

    // With more than one Haven the path starts with the name of the Haven, as in the design.
    private func place(of item: Waiting) -> String {
        let project = item.portal.projectName(of: item.session)
        guard model.havens.count > 1 else {
            return project
        }
        return project.isEmpty ? item.haven.name : "\(item.haven.name) › \(project)"
    }
}

// A tool can report no text. The card then has two lines.
private struct NeedsYouCard: View {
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
        .frame(width: 300, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Palette.warningFill, in: RoundedRectangle(cornerRadius: 16))
        .contentShape(RoundedRectangle(cornerRadius: 16))
    }
}
