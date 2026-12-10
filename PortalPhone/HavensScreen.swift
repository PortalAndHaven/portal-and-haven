import HavenClient
import HavenCore
import HavenLink
import SwiftUI

struct HavensScreen: View {
    @Environment(PhoneModel.self) private var model
    @Binding var path: [UUID]
    let addHaven: () -> Void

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
                    Button(action: addHaven) {
                        Label("Add a Haven", icon: .plus, size: 22)
                    }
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
            Icon(haven.icon, size: 20)
                .frame(width: 36, height: 36)
                .background(Palette.neutralFill, in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 3) {
                Text(haven.name)
                    .font(.system(size: 16, weight: .semibold))
                status
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Icon(.chevronRight, size: 16)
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
            Text("Connecting…")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        } else {
            HStack(spacing: 6) {
                Icon(.wifiOff, size: 13)
                    .foregroundStyle(Palette.warning)
                Text(portal?.refusal == nil ? "Not reachable" : "Doesn't accept this iPhone")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.warningText)
            }
        }
    }
}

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
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
        }
        .background(Palette.listBackground)
        .navigationTitle(haven?.name ?? "Haven")
        .accentBelowTheAlerts()
        .alert("Remove \(haven?.name ?? "this Haven") from Portal?", isPresented: $asksToRemove) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) {
                model.remove(id)
                dismiss()
            }
        } message: {
            let name = haven?.name ?? "this Haven"
            Text("After this, Portal on this iPhone can't open the sessions on \(name). The sessions keep running. To connect again, pair this iPhone with \(name).")
        }
        .textColorInTheAlerts()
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
        case .homeNetwork: "Home network address"
        case .vpn: "VPN address"
        }
    }
}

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
        // An address must stay on one line. So the label of the row wraps when the row is too narrow.
        .fixedSize()
    }
}

private struct Problem: View {
    let haven: String
    let portal: PortalModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Icon(.wifiOff, size: 18)
                Text(portal.refusal == nil ? "Can't reach \(haven)" : "\(haven) doesn't accept this iPhone")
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
        let retry = "Trying again every \(PhoneModel.retrySeconds) seconds."
        if portal.isNotAccepted {
            return "The Mac at \(haven)'s address didn't accept this iPhone. \(retry) If someone removed this iPhone from \(haven)'s devices, remove this Haven from Portal and pair again."
        }
        if let refusal = portal.refusal {
            return refusal
        }
        return "Connect this iPhone to the same network as \(haven), or turn on your VPN. Also check that the Mac is on. \(retry)"
    }
}
