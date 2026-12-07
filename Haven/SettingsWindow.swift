import AppKit
import HavenLink
import SwiftUI

// The settings of Haven. Phase 1 has the tab General. The tab Devices comes with the pairing of
// phase 2.
struct SettingsWindow: View {
    @Environment(HavenModel.self) private var model

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") {
                GeneralSettings()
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

            if model.isOffline {
                FieldHint("Haven does not run at the moment. The name and the sleep setting cannot change now.", color: Palette.warningText)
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
