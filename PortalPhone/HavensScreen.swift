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
                                HavenRow(haven: haven, portal: model.portals[haven.id], problem: model.reachProblem(of: haven))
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

struct HavenRow: View {
    let haven: PairedHaven
    let portal: PortalModel?
    let problem: ReachProblem
    // On the iPad the Haven shows next to the list, so the row opens no other screen.
    var hasAnArrow = true

    // A Haven without a connection object has no keys now. The network is not the reason then.
    private var reason: String {
        guard let portal else {
            return "Not reachable"
        }
        return portal.refusal == nil ? problem.status : "Doesn't accept this \(ThisDevice.name)"
    }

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
            if hasAnArrow {
                Icon(.chevronRight, size: 16)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, hasAnArrow ? 16 : 12)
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
                Text(reason)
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

    var body: some View {
        ScrollView {
            HavenDetails(id: id) {
                dismiss()
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(Palette.listBackground)
        .navigationTitle(model.havens.first { $0.id == id }?.name ?? "Haven")
    }
}

// The addresses and the devices of one Haven, on its own screen of the iPhone and next to the list
// of the iPad.
struct HavenDetails: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.cardFill) private var cardFill
    let id: UUID
    // The user removed this Haven from Portal.
    let removed: () -> Void
    @State private var asksToRemove = false
    @State private var deviceToRemove: Device?
    @State private var problem: String?

    private var haven: PairedHaven? {
        model.havens.first { $0.id == id }
    }

    var body: some View {
        Group {
            if let haven {
                let portal = model.portals[id]
                VStack(spacing: 14) {
                    if model.demo != nil {
                        DemoBanner(close: model.closeDemo)
                    }
                    if let portal, portal.isOffline {
                        Problem(haven: haven.name, portal: portal, problem: model.reachProblem(of: haven))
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
                    let devices = devices(of: haven, portal: portal)
                    if !devices.isEmpty {
                        let canRemove = portal?.takesChanges == true
                        GroupLabel(text: "DEVICES THAT USE THIS HAVEN")
                        ListCard {
                            ForEach(devices) { device in
                                if device.id != devices.first?.id {
                                    RowSeparator(inset: 50)
                                }
                                DeviceRow(device: device, isThisDevice: device.id == devices.first?.id, canRemove: canRemove) {
                                    deviceToRemove = device
                                }
                            }
                        }
                        if !canRemove, devices.count > 1 {
                            GroupHint(text: "A device can only be removed while Portal can reach \(haven.name).")
                        }
                    }
                    // The demo has "Close demo" at the top.
                    if model.demo == nil {
                        Button {
                            asksToRemove = true
                        } label: {
                            Text("Remove this Haven from Portal")
                                .font(.system(size: 16))
                                .foregroundStyle(Palette.red)
                                .frame(maxWidth: .infinity)
                                .frame(height: 46)
                                .background(cardFill, in: RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .accentBelowTheAlerts()
        .alert("Remove \(haven?.name ?? "this Haven") from Portal?", isPresented: $asksToRemove) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) {
                model.remove(id)
                removed()
            }
        } message: {
            let name = haven?.name ?? "this Haven"
            Text("After this, Portal on this \(ThisDevice.name) can't open the sessions on \(name). The sessions keep running. To connect again, pair this \(ThisDevice.name) with \(name).")
        }
        .alert("Remove \(deviceToRemove?.name ?? "this device") from \(haven?.name ?? "this Haven")?", isPresented: asksToRemoveADevice, presenting: deviceToRemove) { device in
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) {
                remove(device)
            }
        } message: { device in
            let name = haven?.name ?? "this Haven"
            Text("After you remove \(device.name), it can't open the sessions on \(name) anymore. To add \(device.name) again, pair it with \(name).")
        }
        .alert("That didn't work", isPresented: hasProblem) {
            Button("OK") {}
        } message: {
            Text(problem ?? "")
        }
        .textColorInTheAlerts()
        #if DEBUG
        .task {
            await showTheQuestionOfTheLaunchArguments()
        }
        #endif
    }

    private var asksToRemoveADevice: Binding<Bool> {
        Binding(get: { deviceToRemove != nil }, set: { if !$0 { deviceToRemove = nil } })
    }

    private var hasProblem: Binding<Bool> {
        Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })
    }

    // The devices that Haven listed at the last connection, with this iPhone first. Portal keeps
    // no list. So after a start of Portal without a connection, the screen shows no devices.
    private func devices(of haven: PairedHaven, portal: PortalModel?) -> [Device] {
        #if DEBUG
        if DebugLaunch.showsSampleDevices {
            return Self.sampleDevices
        }
        #endif
        let own = portal?.snapshot.ownDevice ?? haven.device
        guard let listed = portal?.snapshot.devices, let this = listed.first(where: { $0.id == own }) else {
            return []
        }
        return [this] + listed.filter { $0.id != own }
    }

    // A person who holds the open iPhone of the owner must not be able to take a device of the
    // owner away. So iOS checks the owner before the request goes to Haven.
    private func remove(_ device: Device) {
        guard let connection = model.portals[id]?.connection else {
            return
        }
        let name = haven?.name ?? "this Haven"
        Task {
            switch await OwnerCheck.ask("Remove \(device.name) from \(name).") {
            case .confirmed:
                do {
                    try await connection.removeDevice(device.id)
                } catch {
                    problem = error.localizedDescription
                }
            case .refused:
                break
            case .notPossible:
                problem = Self.noPasscodeProblem
            }
        }
    }

    private static let noPasscodeProblem = "Portal checks that it's you before it removes a device. Set a passcode on this \(ThisDevice.name) first."

    #if DEBUG
    private static let sampleDevices = [
        Device(id: UUID(), name: "iPhone", kind: .iPhone, isConnected: true),
        Device(id: UUID(), name: "iPad", kind: .iPad, isConnected: false),
        Device(id: UUID(), name: "MacBook Pro", kind: .mac, isConnected: false),
    ]

    private func showTheQuestionOfTheLaunchArguments() async {
        guard let question = DebugLaunch.deviceQuestion else {
            return
        }
        try? await Task.sleep(for: .seconds(2))
        switch question {
        case "remove": deviceToRemove = haven.flatMap { devices(of: $0, portal: model.portals[id]).dropFirst().first }
        case "no-passcode": problem = Self.noPasscodeProblem
        default: break
        }
    }
    #endif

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

private struct DeviceRow: View {
    let device: Device
    let isThisDevice: Bool
    let canRemove: Bool
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Icon(device.kind.icon, size: 20)
                .foregroundStyle(.secondary)
            Text(device.name)
                .font(.system(size: 16))
                .frame(maxWidth: .infinity, alignment: .leading)
            if isThisDevice {
                Text("This device")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
            } else {
                Button(action: remove) {
                    Text("Remove")
                        .font(.system(size: 15))
                        .foregroundStyle(canRemove ? Palette.red : Palette.tertiaryLabel)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(RemoveButtonStyle())
                .disabled(!canRemove)
                .accessibilityLabel("Remove \(device.name)")
            }
        }
        .padding(.horizontal, 16)
        // A name of two lines must not touch the lines between the rows.
        .padding(.vertical, 3)
        .frame(minHeight: 50)
    }
}

// The plain style of SwiftUI makes a disabled button lighter. The design gives the color of a
// "Remove" that cannot be used. So this style changes the color only under a finger.
private struct RemoveButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}

private extension DeviceKind {
    var icon: ImageResource {
        switch self {
        case .iPhone: .smartphone
        case .iPad: .tablet
        case .mac: .laptop
        }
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
    @Environment(\.isNextToTheSidebar) private var isNextToTheSidebar
    let address: NetworkAddress?
    let inUse: NetworkAddress?

    var body: some View {
        HStack(spacing: 8) {
            if let address, address == inUse {
                HStack(spacing: 5) {
                    Circle()
                        .fill(Palette.green)
                        .frame(width: 7, height: 7)
                    Text(isNextToTheSidebar ? "Portal uses this address" : "In use")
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
    let problem: ReachProblem

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Icon(.wifiOff, size: 18)
                Text(portal.refusal == nil ? "Can't reach \(haven)" : "\(haven) doesn't accept this \(ThisDevice.name)")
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
        if portal.isNotAccepted {
            return "The Mac at \(haven)'s address didn't accept this \(ThisDevice.name). Trying again every \(PhoneModel.retrySeconds) seconds. If someone removed this \(ThisDevice.name) from \(haven)'s devices, remove this Haven from Portal and pair again."
        }
        if let refusal = portal.refusal {
            return refusal
        }
        return problem.text(for: haven)
    }
}
