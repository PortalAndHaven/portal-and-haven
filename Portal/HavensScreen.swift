import AppKit
import HavenClient
import HavenCore
import HavenLink
import SwiftUI

// The screen "Havens" of the drawings "Havens · Mac" and "Haven · Mac": the list of the Havens
// of this Mac, and the details of the chosen one.
struct HavensScreen: View {
    @Environment(MacModel.self) private var mac

    var body: some View {
        VStack(spacing: 0) {
            DetailToolbar(title: "Havens", subtitle: "A Haven is a Mac that keeps your sessions running.") {
                Button {
                    mac.addsAHaven = true
                } label: {
                    HStack(spacing: 5) {
                        Icon(.plus, size: 12)
                        Text("Add a Haven")
                    }
                }
                .buttonStyle(ToolbarButtonStyle())
            }

            HStack(alignment: .top, spacing: 22) {
                VStack(spacing: 1) {
                    ForEach(mac.slots, id: \.self) { slot in
                        HavenListRow(slot: slot, isChosen: slot == chosen) {
                            mac.chosenOnTheHavensScreen = slot
                        }
                    }
                }
                .padding(4)
                .frame(width: 260)
                .background(Palette.groupBackground, in: RoundedRectangle(cornerRadius: 10))

                ScrollView {
                    if let portal = mac.portal(chosen) {
                        HavenDetails(slot: chosen)
                            .environment(portal)
                            .frame(maxWidth: 520, alignment: .leading)
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .padding(.top, 8)
            .padding(.horizontal, 22)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .navigationTitle("Havens")
    }

    // A Haven that the user removed is no longer in the list.
    private var chosen: HavenSlot {
        mac.slots.contains(mac.chosenOnTheHavensScreen) ? mac.chosenOnTheHavensScreen : mac.slots.first ?? .thisMac
    }
}

// The button of the toolbar: white with a border, as "Add a Haven" in the drawing.
private struct ToolbarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13))
            .foregroundStyle(Palette.label)
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .frame(minHeight: 24)
            .background(Palette.controlBackground, in: .rect(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.controlBorder))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(.rect(cornerRadius: 6))
    }
}

private struct HavenListRow: View {
    @Environment(MacModel.self) private var mac
    let slot: HavenSlot
    let isChosen: Bool
    let choose: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Icon(mac.icon(of: slot), size: 16)
                .foregroundStyle(isChosen ? Palette.accent : Palette.secondaryLabel)
            VStack(alignment: .leading, spacing: 2) {
                Text(mac.name(of: slot))
                    .font(.system(size: 13, weight: isChosen ? .semibold : .medium))
                    .foregroundStyle(isChosen ? AnyShapeStyle(Palette.accent) : AnyShapeStyle(.primary))
                    .lineLimit(1)
                if let portal = mac.portal(slot) {
                    HavenStatus(portal: portal, problem: mac.reachProblem(of: slot), needsAnUpdate: mac.appThatNeedsAnUpdate(toReach: slot) != nil)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(height: 44)
        .background(isChosen ? Palette.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture(perform: choose)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { choose() }
    }
}

// The line below the name of a Haven, as on the iPhone.
private struct HavenStatus: View {
    let portal: PortalModel
    let problem: ReachProblem?
    let needsAnUpdate: Bool

    var body: some View {
        HStack(spacing: 6) {
            if portal.isConnected {
                Circle()
                    .fill(Palette.green)
                    .frame(width: 6, height: 6)
                let count = portal.snapshot.sessions.filter { !$0.isEnded }.count
                Text("Online · \(count) \(count == 1 ? "session" : "sessions")")
            } else if portal.isConnecting {
                Text("Connecting…")
            } else if needsAnUpdate {
                Icon(.refreshCw, size: 11)
                    .foregroundStyle(Palette.warning)
                Text("Update needed")
                    .foregroundStyle(Palette.warningText)
            } else {
                Icon(.wifiOff, size: 11)
                    .foregroundStyle(Palette.warning)
                Text(problem?.statusOnTheMac ?? "Not reachable")
                    .foregroundStyle(Palette.warningText)
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

private struct HavenDetails: View {
    private static let vpnSettings = URL(string: "x-apple.systempreferences:com.apple.NetworkExtensionSettingsUI.NESettingsUIExtension")

    @Environment(MacModel.self) private var mac
    @Environment(PortalModel.self) private var portal
    let slot: HavenSlot

    var body: some View {
        let name = mac.name(of: slot)
        VStack(alignment: .leading, spacing: 14) {
            Text(name)
                .font(.system(size: 17, weight: .semibold))

            if let app = mac.appThatNeedsAnUpdate(toReach: slot) {
                updateBox(for: app)
            } else if portal.isOffline {
                problemBox(name: name)
            }

            InfoBox {
                ForEach(Array(AddressKind.shown.enumerated()), id: \.element) { index, kind in
                    InfoRow(label: kind.label, hasLine: index > 0) {
                        AddressValue(address: address(of: kind), inUse: slot == .thisMac ? nil : portal.addressInUse)
                    }
                }
                InfoRow(label: "Last seen", hasLine: true) {
                    Text(lastSeen)
                }
                InfoRow(label: "Sessions", hasLine: true) {
                    Text("\(portal.snapshot.sessions.filter { !$0.isEnded }.count)")
                }
            }

            let devices = devices
            if !devices.isEmpty {
                Text("Devices that use this Haven")
                    .font(.system(size: 13, weight: .semibold))
                InfoBox {
                    ForEach(Array(devices.enumerated()), id: \.element.id) { index, device in
                        DeviceRow(device: device, isThisDevice: device.id == ownDevice, canRemove: portal.takesChanges, hasLine: index > 0) {
                            mac.removesDevice = RemovedDevice(slot: slot, device: device)
                        }
                    }
                }
                if !portal.isConnected, devices.contains(where: { $0.id != ownDevice }) {
                    Text("A device can only be removed while Portal can reach \(name).")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            // The Haven on this Mac needs no pairing. So it cannot leave Portal.
            if case .paired(let id) = slot {
                HStack {
                    Spacer()
                    Button {
                        mac.removesHaven = id
                    } label: {
                        // In a narrow window the text takes two lines and is not cut.
                        Text("Remove this Haven from Portal")
                            .foregroundStyle(Palette.red)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .buttonStyle(ToolbarButtonStyle())
                }
            }
        }
        .padding(.bottom, 22)
    }

    private func updateBox(for app: AppPair.App) -> some View {
        let notice = AppPair.noticeInPortal(for: app)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Icon(.refreshCw, size: 14)
                Text(notice.title)
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(Palette.warningText)
            Text(notice.message)
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(notice.button) { mac.update(app) }
                    .buttonStyle(PortalButtonStyle(kind: .main))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.warningFill, in: RoundedRectangle(cornerRadius: 10))
    }

    private func problemBox(name: String) -> some View {
        let problem = mac.reachProblem(of: slot)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Icon(.wifiOff, size: 14)
                Text("Can't reach \(name)")
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(Palette.warningText)
            Text(problem == .vpnOff ? "Your VPN is off. Turn on your VPN to reach \(name) from outside your home." : "\(name) is offline. Trying again every \(portal.connection.retrySeconds) seconds.")
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
            if problem == .vpnOff {
                HStack {
                    Spacer()
                    Button("Open VPN Settings") {
                        if let link = Self.vpnSettings {
                            NSWorkspace.shared.open(link)
                        }
                    }
                    .buttonStyle(PortalButtonStyle(kind: .main))
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.warningFill, in: RoundedRectangle(cornerRadius: 10))
    }

    // Haven gives a device its addresses. A client on the same Mac gets the networks of the Mac
    // with the ones that Haven listens on.
    private var addresses: [HavenAddress] {
        guard slot != .thisMac else {
            return portal.snapshot.networks.filter(\.isListening).map { HavenAddress(kind: $0.kind, address: $0.address) }
        }
        if !portal.snapshot.addresses.isEmpty {
            return portal.snapshot.addresses
        }
        return mac.pairedHaven(slot)?.addresses ?? []
    }

    private func address(of kind: AddressKind) -> NetworkAddress? {
        addresses.first { $0.kind == kind }?.address
    }

    // The device of this Mac first, as on the iPhone. The Haven on this Mac has no such device.
    private var ownDevice: UUID? {
        mac.pairedHaven(slot)?.device
    }

    private var devices: [Device] {
        let all = portal.snapshot.devices
        guard let ownDevice, let own = all.first(where: { $0.id == ownDevice }) else {
            return all
        }
        return [own] + all.filter { $0.id != ownDevice }
    }

    private var lastSeen: String {
        if portal.isConnected {
            return "Now"
        }
        guard let date = mac.pairedHaven(slot)?.lastSeen else {
            return slot == .thisMac ? "-" : "Never"
        }
        let time = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(date) {
            return "Today at \(time)"
        }
        if Calendar.current.isDateInYesterday(date) {
            return "Yesterday at \(time)"
        }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}

private struct InfoBox<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .background(Palette.groupBackground, in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct InfoRow<Value: View>: View {
    let label: String
    let hasLine: Bool
    @ViewBuilder let value: Value

    var body: some View {
        // The label and the value each stay readable. When the two do not fit on one line, the
        // value goes below its label. A label that may shrink breaks into one letter on each line.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                Text(label)
                    .fixedSize()
                Spacer(minLength: 10)
                value
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                    .fixedSize(horizontal: false, vertical: true)
                value
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .frame(minHeight: 34)
        .overlay(alignment: .top) {
            if hasLine {
                Rectangle()
                    .fill(Palette.separator)
                    .frame(height: 1)
            }
        }
    }
}

private struct DeviceRow: View {
    let device: Device
    let isThisDevice: Bool
    let canRemove: Bool
    let hasLine: Bool
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Icon(device.kind.icon, size: 15)
                .foregroundStyle(Palette.secondaryLabel)
            Text(device.name)
                .font(.system(size: 13))
                .lineLimit(1)
            Spacer()
            if isThisDevice {
                Text("This device")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                Button(action: remove) {
                    Text("Remove")
                        .font(.system(size: 12))
                        .foregroundStyle(canRemove ? Palette.red : Palette.tertiaryLabel)
                }
                .buttonStyle(.plain)
                .disabled(!canRemove)
                .accessibilityLabel("Remove \(device.name)")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
        .overlay(alignment: .top) {
            if hasLine {
                Rectangle()
                    .fill(Palette.separator)
                    .frame(height: 1)
            }
        }
    }
}

private struct AddressValue: View {
    let address: NetworkAddress?
    let inUse: NetworkAddress?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                mark
                addressText
            }
            .fixedSize()
            VStack(alignment: .leading, spacing: 2) {
                mark
                    .fixedSize()
                addressText
                    .fixedSize()
            }
        }
    }

    @ViewBuilder private var mark: some View {
        if let address, address == inUse {
            HStack(spacing: 5) {
                Circle()
                    .fill(Palette.green)
                    .frame(width: 7, height: 7)
                Text("Portal uses this address")
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var addressText: some View {
        Text(address?.description ?? "Not in use on the Mac")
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

extension DeviceKind {
    var icon: ImageResource {
        switch self {
        case .iPhone: .smartphone
        case .iPad: .tablet
        case .mac: .laptop
        }
    }
}

extension ReachProblem {
    // The status of a Haven in the list of the screen "Havens", in the words of the iPhone. The
    // iPhone has one more reason, no network, with a text that names the iPhone. The Mac shows
    // "Not reachable" for that one.
    var statusOnTheMac: String {
        switch self {
        case .vpnOff: "Not reachable · your VPN is off"
        case .vpnOn: "Not reachable · no answer over VPN"
        case .sameRange: "Not reachable · Mac doesn't answer"
        case .noNetwork: "Not reachable"
        }
    }
}

// The device that the question "Remove ... from ...?" is about.
struct RemovedDevice: Equatable {
    let slot: HavenSlot
    let device: Device
}
