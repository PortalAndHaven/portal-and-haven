import HavenClient
import HavenLink
import SwiftUI

// The results of the search of the screen Sessions, as in the drawings "Home · iPhone · Search"
// and "Home · iPhone · Search no results".
struct SearchResults: View {
    // A row of a Haven without a connection has this opacity, as in the list.
    private static let opacityWithoutConnection = 0.45

    @Environment(PhoneModel.self) private var model
    let search: SessionSearch
    let open: (SessionRoute) -> Void

    private struct Found: Identifiable {
        let haven: PairedHaven
        let portal: PortalModel
        let session: SessionSummary

        var id: SessionRoute {
            SessionRoute(haven: haven.id, session: session.id)
        }
    }

    private var found: [Found] {
        model.havens.flatMap { haven -> [Found] in
            guard let portal = model.portals[haven.id] else {
                return []
            }
            return portal.snapshot.sessions(matching: search).map { Found(haven: haven, portal: portal, session: $0) }
        }
    }

    var body: some View {
        let found = found

        if found.isEmpty {
            VStack(spacing: 10) {
                Icon(.search, size: 40)
                    .foregroundStyle(Palette.tertiaryLabel)
                Text("No sessions match \"\(search.text)\"")
                    .font(.system(size: 17, weight: .semibold))
                    .multilineTextAlignment(.center)
                Text("Search looks at session names, ticket numbers, projects and groups.")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.top, 60)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text(SessionCount.text(found.count))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.secondaryLabel)
                ListCard {
                    ForEach(Array(found.enumerated()), id: \.element.id) { index, item in
                        if index > 0 {
                            RowSeparator(inset: 46)
                        }
                        Button {
                            open(item.id)
                        } label: {
                            ResultRow(session: item.session, detail: detail(of: item))
                        }
                        .buttonStyle(.plain)
                        .opacity(item.portal.isConnected ? 1 : Self.opacityWithoutConnection)
                    }
                }
            }
        }
    }

    // "Acme Booking API · Working". With more than one Haven the path starts with the name of
    // the Haven, as in the other lists.
    private func detail(of item: Found) -> String {
        let project = item.portal.projectName(of: item.session)
        let place = model.havens.count > 1 ? (project.isEmpty ? item.haven.name : "\(item.haven.name) › \(project)") : project
        return place.isEmpty ? item.session.stateLabel : "\(place) · \(item.session.stateLabel)"
    }
}

private struct ResultRow: View {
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
