import HavenClient
import HavenCore
import HavenLink
import SwiftUI

// The tab Havens: each Mac that this iPhone is paired with.
struct HavensScreen: View {
    @Environment(PhoneModel.self) private var model
    let addHaven: () -> Void
    @State private var path: [UUID] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 14) {
                    Text("A Haven is a Mac that keeps your sessions running.")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    ListCard {
                        ForEach(model.havens) { haven in
                            if haven.id != model.havens.first?.id {
                                RowSeparator(inset: 62)
                            }
                            NavigationLink(value: haven.id) {
                                HavenRow(haven: haven, portal: model.portals[haven.id])
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(Palette.listBackground)
            .refreshable {
                await model.retryNow()
            }
            .navigationTitle("Havens")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Add a Haven", systemImage: "plus", action: addHaven)
                        .buttonStyle(.glassProminent)
                        .tint(Palette.primaryButton)
                }
            }
            .navigationDestination(for: UUID.self) { id in
                HavenScreen(id: id)
            }
            #if DEBUG
            .task {
                if DebugLaunch.screen == "haven", let first = model.havens.first {
                    path = [first.id]
                }
            }
            #endif
        }
    }
}

private struct HavenRow: View {
    let haven: PairedHaven
    let portal: PortalModel?

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "desktopcomputer")
                .font(.system(size: 16))
                .frame(width: 36, height: 36)
                .background(Palette.neutralFill, in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 3) {
                Text(haven.name)
                    .font(.system(size: 16, weight: .semibold))
                status
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .frame(height: 64)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var status: some View {
        if let portal, portal.isConnected {
            let count = portal.snapshot.sessions.filter { !$0.isEnded }.count
            HStack(spacing: 6) {
                Circle()
                    .fill(Palette.green)
                    .frame(width: 7, height: 7)
                Text("Online · \(count) \(count == 1 ? "session" : "sessions")")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
        } else if let portal, portal.isConnecting {
            Text("Portal connects")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        } else {
            HStack(spacing: 6) {
                Image(systemName: "wifi.slash")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.warning)
                Text(portal?.refusal == nil ? "Not reachable" : "Does not accept this iPhone")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.warningText)
            }
        }
    }
}

// One Haven: its addresses, when Portal saw it, and "Remove this Haven from Portal".
struct HavenScreen: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var asksToRemove = false

    private var haven: PairedHaven? {
        model.havens.first { $0.id == id }
    }

    var body: some View {
        ScrollView {
            if let haven {
                let portal = model.portals[id]
                VStack(spacing: 14) {
                    if let portal, portal.isOffline {
                        Problem(haven: haven.name, portal: portal)
                    }
                    ListCard {
                        ForEach(AddressKind.shown, id: \.self) { kind in
                            ValueRow(label: kind.label) {
                                AddressValue(address: address(of: kind, in: haven, inUse: portal?.addressInUse), inUse: portal?.addressInUse)
                            }
                            RowSeparator()
                        }
                        ValueRow(label: "Last seen") {
                            Text(lastSeen(of: haven, portal: portal))
                                .font(.system(size: 16))
                                .foregroundStyle(.secondary)
                        }
                        RowSeparator()
                        ValueRow(label: "Sessions") {
                            Text(portal.map { "\($0.snapshot.sessions.filter { !$0.isEnded }.count)" } ?? "-")
                                .font(.system(size: 16))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Button {
                        asksToRemove = true
                    } label: {
                        Text("Remove this Haven from Portal")
                            .font(.system(size: 16))
                            .foregroundStyle(Palette.red)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(Palette.listCard, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 10)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
        }
        .background(Palette.listBackground)
        .navigationTitle(haven?.name ?? "Haven")
        .alert("Remove \(haven?.name ?? "this Haven") from Portal?", isPresented: $asksToRemove) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) {
                model.remove(id)
                dismiss()
            }
        } message: {
            let name = haven?.name ?? "this Haven"
            Text("Portal on this iPhone then cannot open the sessions on \(name). The sessions continue to run. To connect again, pair this iPhone with \(name).")
        }
    }

    // A Haven can have more than one address of a kind. The row then shows the address that the
    // connection uses, or else the first one.
    private func address(of kind: AddressKind, in haven: PairedHaven, inUse: NetworkAddress?) -> NetworkAddress? {
        let addresses = haven.addresses.filter { $0.kind == kind }.map(\.address)
        return addresses.first { $0 == inUse } ?? addresses.first
    }

    private func lastSeen(of haven: PairedHaven, portal: PortalModel?) -> String {
        if portal?.isConnected == true {
            return "Now"
        }
        guard let lastSeen = haven.lastSeen else {
            return "Never"
        }
        let time = lastSeen.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(lastSeen) {
            return "Today at \(time)"
        }
        if Calendar.current.isDateInYesterday(lastSeen) {
            return "Yesterday at \(time)"
        }
        return lastSeen.formatted(date: .abbreviated, time: .shortened)
    }
}

private extension AddressKind {
    static let shown: [AddressKind] = [.homeNetwork, .vpn]

    var label: String {
        switch self {
        case .homeNetwork: "Wi-Fi address"
        case .vpn: "VPN address"
        }
    }
}

// An address of the Haven, with a mark when the connection uses it now.
private struct AddressValue: View {
    let address: NetworkAddress?
    let inUse: NetworkAddress?

    var body: some View {
        HStack(spacing: 8) {
            if let address, address == inUse {
                HStack(spacing: 5) {
                    Circle()
                        .fill(Palette.green)
                        .frame(width: 7, height: 7)
                    Text("In use")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Portal uses this address")
            }
            Text(address?.description ?? "Not in use on the Mac")
                .font(.system(size: 16))
                .foregroundStyle(.secondary)
        }
    }
}

// Why Portal cannot reach the Haven, and what the user can do.
private struct Problem: View {
    let haven: String
    let portal: PortalModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "wifi.slash")
                    .font(.system(size: 15, weight: .semibold))
                Text(portal.refusal == nil ? "Portal cannot reach \(haven)" : "\(haven) does not accept this iPhone")
                    .font(.system(size: 16, weight: .semibold))
            }
            .foregroundStyle(Palette.warningText)
            Text(text)
                .font(.system(size: 15))
                .fixedSize(horizontal: false, vertical: true)
            if let retry = portal.retry {
                Button("Retry now", action: retry)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                    .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Palette.warningFill, in: RoundedRectangle(cornerRadius: 16))
    }

    private var text: String {
        let retry = "Portal tries again every \(PhoneModel.retrySeconds) seconds."
        if portal.isNotAccepted {
            return "The Mac at the address of \(haven) did not accept this iPhone. \(retry) If somebody removed this iPhone from the devices of \(haven), remove this Haven from Portal and pair again."
        }
        if let refusal = portal.refusal {
            return refusal
        }
        return "Connect this iPhone to the same Wi-Fi as \(haven), or turn on your VPN. Check also that the Mac is on. \(retry)"
    }
}
