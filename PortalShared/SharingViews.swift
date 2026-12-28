import HavenCore
import HavenLink
import SwiftUI

extension Project {
    var icon: ImageResource {
        guard !hasSharedSessions else {
            return .users
        }
        return isHomeFolder ? .house : .folder
    }
}

// The label above a session that is shared: "Shared" for the user who shares it, and "View only" for the
// person who looks at it.
struct SharingBadge: View {
    enum Kind {
        case shared
        case viewOnly
    }

    let kind: Kind
    // The iPad has the badge in the size of the component. On the Mac it is smaller.
    var isLarge = false

    var body: some View {
        HStack(spacing: 5) {
            Icon(kind == .shared ? .users : .eye, size: isLarge ? 15 : 14)
            Text(kind == .shared ? "Shared" : SharingTexts.viewOnly)
                .font(.system(size: isLarge ? 12 : 11, weight: .semibold))
        }
        .foregroundStyle(kind == .shared ? Palette.accent : Palette.secondaryLabel)
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(kind == .shared ? Palette.accentFill : Palette.neutralFill, in: Capsule())
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

// The items of a menu that tell who can look at a session and that stop it, as in the drawings "Session ·
// Mac · Shared · Menu" and "Session · iPhone · Shared · Menu". It has no state of Haven of its own: see
// `Steady`.
struct SharedWithValue: Equatable {
    struct Row: Equatable, Identifiable {
        let person: UUID
        let name: String
        let end: String
        let isLooking: Bool

        var id: UUID { person }
    }

    // Nil for a session that Haven did not list yet. Nobody can look at that one.
    let session: SessionID?
    let rows: [Row]
    let takesChanges: Bool

    init(_ session: SessionID?, in model: PortalModel) {
        self.session = session
        rows = (session.map(model.shares(of:)) ?? []).map { Row(person: $0.person.id, name: $0.person.name, end: $0.share.end, isLooking: $0.share.isLooking) }
        takesChanges = model.takesChanges
    }
}

struct StopSharingItems: View {
    let model: PortalModel
    let value: SharedWithValue

    #if os(macOS)
    var body: some View {
        if value.rows.count > 1 {
            ForEach(value.rows) { row in
                button("Stop sharing with \(row.name)", with: row.person)
            }
        }
        button(value.rows.count == 1 ? "Stop sharing" : "Stop sharing with everybody", with: nil)
    }

    private func button(_ title: String, with person: UUID?) -> some View {
        Button(title, role: person == nil ? .destructive : nil) {
            stop(with: person)
        }
        .disabled(!value.takesChanges)
    }
    #else
    var body: some View {
        ForEach(value.rows) { row in
            Section("\(row.name) · \(row.end)") {
                button("Stop sharing", with: row.person)
            }
        }
        if value.rows.count > 1 {
            Section {
                button("Stop sharing with everybody", with: nil)
            }
        }
    }

    // The item is next to "End session", and only that one is red.
    private func button(_ title: LocalizedStringKey, with person: UUID?) -> some View {
        Button {
            stop(with: person)
        } label: {
            Label(title, icon: .eyeOff, size: 19)
        }
        .disabled(!value.takesChanges)
    }
    #endif

    private func stop(with person: UUID?) {
        if let session = value.session {
            model.stopSharing(session, with: person)
        }
    }
}

// The drawings "Home · Nothing shared": nobody shares a session with this user now.
struct NothingShared: View {
    #if os(macOS)
    private static let icon: CGFloat = 26
    private static let circle: CGFloat = 56
    private static let gap: CGFloat = 10
    private static let title = Font.system(size: 17, weight: .semibold)
    private static let text: CGFloat = 13
    private static let lineHeight = 1.35
    #else
    private static let icon: CGFloat = 32
    private static let circle: CGFloat = 72
    private static let gap: CGFloat = 12
    private static let title = Font.system(size: 20, weight: .bold)
    private static let text: CGFloat = 16
    private static let lineHeight = 1.3
    #endif

    // Nil for more than one Haven.
    let haven: String?
    // The Overview of the iPad has more room.
    var isLarge = false
    // Nil for a user who has a Haven of their own.
    var addHaven: (() -> Void)?

    private var text: String {
        let whereItShows = SharingTexts.whereASharedSessionShows(from: haven)
        return addHaven == nil ? whereItShows : "\(whereItShows) \(SharingTexts.toOpenYourOwnSessions)"
    }

    var body: some View {
        VStack(spacing: Self.gap) {
            Icon(.users, size: Self.icon)
                .foregroundStyle(Palette.accent)
                .frame(width: Self.circle, height: Self.circle)
                .background(Palette.accentFill, in: Circle())
            Text(SharingTexts.nothingSharedTitle)
                .font(isLarge ? .system(size: 22, weight: .bold) : Self.title)
            Text(text)
                .font(.system(size: Self.text))
                .designLineHeight(Self.lineHeight)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: isLarge ? 340 : 300)
            if let addHaven {
                button(addHaven)
                    .padding(.top, 8)
            }
        }
    }

    #if os(macOS)
    private func button(_ addHaven: @escaping () -> Void) -> some View {
        Button(action: addHaven) {
            HStack(spacing: 6) {
                Icon(.plus, size: 13)
                Text("Add a Haven")
            }
        }
        .buttonStyle(PortalButtonStyle(kind: .main))
    }
    #else
    private func button(_ addHaven: @escaping () -> Void) -> some View {
        CapsuleButton(title: "Add a Haven", icon: .plus, action: addHaven)
    }
    #endif
}
