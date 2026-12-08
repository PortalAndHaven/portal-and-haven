import AppKit
import HavenLink
import SwiftUI

// The settings of Haven: the tab General and the tab Devices.
struct SettingsWindow: View {
    @Environment(HavenModel.self) private var model

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") {
                GeneralSettings()
            }
            Tab("Devices", systemImage: "macbook.and.iphone") {
                DeviceSettings()
            }
        }
        .frame(width: 620)
        .background(Palette.windowBackground)
        .tint(Palette.primaryButton)
        .alert("Haven could not do this", isPresented: hasProblem) {
            Button("OK") {}
        } message: {
            Text(model.problem ?? "")
        }
    }

    private var hasProblem: Binding<Bool> {
        Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })
    }
}

private struct GeneralSettings: View {
    @Environment(HavenModel.self) private var model
    @State private var name = ""
    @FocusState private var nameHasFocus: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsField(label: "Name", labelOffset: 5) {
                TextField("Name", text: $name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .padding(.horizontal, 8)
                    .frame(width: 220, height: 26)
                    .background(Palette.controlBackground, in: .rect(cornerRadius: 6))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.controlBorder)
                    }
                    .focused($nameHasFocus)
                    .onSubmit(saveName)
                    .disabled(!model.isConnected)
                FieldHint("Portal shows this name on your devices.")
            }

            SettingsField(label: "Start") {
                SettingsSwitch(
                    label: "Start Haven at login",
                    isOn: Binding(get: { model.login.isOn }, set: { model.login.setOn($0) })
                )

                if model.login.needsApproval {
                    FieldHint("Turn on Haven in System Settings > General > Login Items & Extensions. Then Haven starts at login.", color: Palette.warningText)
                }
                if let error = model.login.lastError {
                    FieldHint(error, color: Palette.warningText)
                }
            }

            SettingsField(label: "Sleep") {
                SettingsSwitch(
                    label: "Keep this Mac awake while sessions run",
                    isOn: Binding(get: { model.settings?.keepsMacAwake ?? true }, set: { model.setKeepsMacAwake($0) })
                )
                .disabled(model.settings == nil || !model.isConnected)
                FieldHint("Portal cannot reach a Mac that sleeps.")
            }

            SettingsField(label: "Addresses") {
                AddressSwitch(kind: .homeNetwork)
                AddressSwitch(kind: .vpn)
                FieldHint("Your devices connect to these addresses. On your home network, Portal uses the address of that network. Haven tells you when an address that is on is not available.")
            }

            if model.isOffline {
                FieldHint("Haven does not run at the moment. The name, the sleep setting and the addresses cannot change now.", color: Palette.warningText)
            }
        }
        .padding(EdgeInsets(top: 20, leading: 28, bottom: 24, trailing: 28))
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            name = model.havenName
            model.login.refresh()
            Task { await model.loadSettings() }
        }
        .onChange(of: model.havenName) {
            if !nameHasFocus {
                name = model.havenName
            }
        }
        .onChange(of: name) {
            if name.count > HavenInfo.longestName {
                name = String(name.prefix(HavenInfo.longestName))
            }
        }
        .onChange(of: nameHasFocus) {
            if !nameHasFocus {
                saveName()
            }
        }
        .onDisappear {
            // A window that closes cannot show why a change failed. So it saves only when Haven runs.
            if model.isConnected {
                saveName()
            }
        }
    }

    // An empty name gives the old name back.
    private func saveName() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != model.havenName else {
            name = model.havenName
            return
        }
        model.rename(to: trimmed)
    }
}

// One switch of "Addresses": the home network or the VPN, with the address that the Mac has for
// it now. An address that is on and that the Mac does not have shows in orange.
private struct AddressSwitch: View {
    @Environment(HavenModel.self) private var model
    let kind: AddressKind

    var body: some View {
        let networks = model.networks(of: kind)
        let isOn = model.listens(on: kind)
        // The switch is on, and Haven listens on no address of this kind.
        let hasProblem = isOn && model.isConnected && !networks.contains(where: \.isListening)

        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                SmallSwitch(label: kind.title, isOn: Binding(get: { isOn }, set: { model.setListens(on: kind, $0) }))
                Text(networks.isEmpty ? missingText : NetworkNames.list(networks))
                    .font(.system(size: 13))
                    .foregroundStyle(hasProblem ? AnyShapeStyle(Palette.warningText) : AnyShapeStyle(.primary))
            }

            if hasProblem, !networks.isEmpty {
                Text("Haven cannot listen on this address. A different program can have its port.")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.warningText)
            }
        }
        .disabled(model.settings == nil || !model.isConnected)
    }

    private var missingText: String {
        switch kind {
        case .homeNetwork: "Home network · this Mac is not on a network"
        case .vpn: "VPN · no VPN is on"
        }
    }
}

// The tab Devices: each device that can open the sessions on this Mac.
private struct DeviceSettings: View {
    @Environment(HavenModel.self) private var model
    @State private var deviceToRemove: Device?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text("These devices can open the sessions on this Mac.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                AddDeviceButton()
                    .disabled(!model.isConnected)
            }

            if model.devices.isEmpty {
                emptyList
            } else {
                RowGroup(rowHeight: 52) {
                    ForEach(model.devices) { device in
                        row(for: device)
                    }
                }
            }

            FieldHint(
                model.isOffline
                    ? "Haven does not run at the moment. The devices cannot change now."
                    : "Remove a device that you lost or that you do not use anymore.",
                color: model.isOffline ? Palette.warningText : nil
            )
        }
        .padding(EdgeInsets(top: 20, leading: 28, bottom: 24, trailing: 28))
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(item: $deviceToRemove) { device in
            RemoveDeviceSheet(device: device) {
                model.remove(device)
            }
        }
    }

    private func row(for device: Device) -> some View {
        HStack(spacing: 12) {
            Image(systemName: device.kind.systemImage)
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .frame(width: 18)
                .accessibilityLabel(device.kind.title)

            VStack(alignment: .leading, spacing: 2) {
                Text(device.name)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                DeviceStateLabel(device: device, showsLastSeen: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button("Remove") {
                deviceToRemove = device
            }
            .buttonStyle(.havenRemoval)
            .disabled(!model.isConnected)
        }
        .padding(.horizontal, 2)
    }

    private var emptyList: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("No device is paired with this Mac")
                .font(.system(size: 13, weight: .medium))
            Text("Click Add a device to pair an iPhone or an iPad.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.groupBackground, in: .rect(cornerRadius: 10))
    }
}

// The question before Haven removes a device.
private struct RemoveDeviceSheet: View {
    @Environment(\.dismiss) private var dismiss
    let device: Device
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Remove \(device.name)?")
                .font(.system(size: 15, weight: .semibold))
            Text("After you remove \(device.name), it cannot open the sessions on this Mac. To add \(device.name) again, click Add a device.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .buttonStyle(.havenLarge)
                .keyboardShortcut(.cancelAction)

                Button("Remove") {
                    remove()
                    dismiss()
                }
                .buttonStyle(.havenLargeDestructive)
            }
            .padding(.top, 8)
        }
        .padding(20)
        .frame(width: 440)
        .background(Palette.windowBackground)
    }
}

// One row of the settings: the label at the left and the controls at the right.
private struct SettingsField<Controls: View>: View {
    let label: String
    var labelOffset: CGFloat = 0
    @ViewBuilder let controls: Controls

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .font(.system(size: 13))
                .padding(.top, labelOffset)
                .frame(width: 170, alignment: .leading)

            VStack(alignment: .leading, spacing: 8) {
                controls
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct SettingsSwitch: View {
    let label: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 8) {
            SmallSwitch(label: label, isOn: $isOn)
            Text(label)
                .font(.system(size: 13))
        }
    }
}

private struct FieldHint: View {
    let text: String
    var color: Color?

    init(_ text: String, color: Color? = nil) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(color.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
            .fixedSize(horizontal: false, vertical: true)
    }
}
