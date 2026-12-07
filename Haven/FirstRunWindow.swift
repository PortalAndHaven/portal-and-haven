import AppKit
import HavenCore
import HavenLink
import SwiftUI

// The first run shows at each start until the user clicks "Done". Phase 1 has the steps
// Permissions and Ready. The steps Connection and Devices come with the pairing of phase 2.
struct FirstRunWindow: View {
    static let id = "first-run"
    private static let titleBarHeight = NSWindow.frameRect(forContentRect: .zero, styleMask: [.titled]).height

    enum Step: Int, CaseIterable {
        case permissions = 1
        case ready

        var title: String {
            switch self {
            case .permissions: "Permissions"
            case .ready: "Ready"
            }
        }
    }

    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(HavenModel.self) private var model
    @State private var step = Step.permissions
    @State private var startAtLogin = true
    @State private var keepsMacAwake = true

    private var permissionsReady: Bool {
        model.daemon.isEnabled && model.canOpenAllFiles
    }

    var body: some View {
        HStack(spacing: 0) {
            StepList(step: step)
                .frame(width: 200)
                .padding(8)

            VStack(alignment: .leading, spacing: 14) {
                switch step {
                case .permissions:
                    PermissionsStep()
                case .ready:
                    ReadyStep(startAtLogin: $startAtLogin, keepsMacAwake: $keepsMacAwake)
                }

                Spacer(minLength: 0)

                footer
            }
            .padding(EdgeInsets(top: 36, leading: 24, bottom: 28, trailing: 40))
        }
        .frame(width: 940, height: 640)
        // macOS keeps room for a title bar, also when the window shows none. The content starts
        // at the top edge of the window, as in the design. So the window is 640 points high.
        .padding(.top, -Self.titleBarHeight)
        .background(Palette.windowBackground)
        .background(WindowButtonPlacer(center: CGPoint(x: 28, y: 28)))
        .tint(Palette.primaryButton)
        .onAppear {
            NSApplication.shared.activate()

            if HavenModel.firstRunIsDone {
                startAtLogin = model.login.isOn
            }

            #if DEBUG
            if DebugLaunch.startsAtReadyStep {
                step = .ready
            }
            #endif
        }
        .onChange(of: model.settings, initial: true) {
            if let settings = model.settings {
                keepsMacAwake = settings.keepsMacAwake
            }
        }
        .onDisappear {
            // A user who closes the window early still gets a Haven that works.
            if !HavenModel.firstRunIsDone {
                model.daemon.registerIfNeeded()
            }
        }
        .alert("Haven could not do this", isPresented: hasProblem) {
            Button("OK") {}
        } message: {
            Text(model.problem ?? "")
        }
    }

    private var hasProblem: Binding<Bool> {
        Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if step == .ready {
                Button("Back") {
                    step = .permissions
                }
                .buttonStyle(.haven)
            }

            Spacer()

            if step == .permissions, !permissionsReady {
                ProgressView()
                    .controlSize(.small)
                Text("Allow Haven to continue.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            Button(step == .ready ? "Done" : "Continue") {
                next()
            }
            .buttonStyle(.havenMain)
            .keyboardShortcut(.defaultAction)
            .disabled(step == .permissions && !permissionsReady)
        }
    }

    private func next() {
        guard step == .ready else {
            step = .ready
            return
        }

        if startAtLogin != model.login.isOn {
            model.login.setOn(startAtLogin)
        }
        if keepsMacAwake != model.settings?.keepsMacAwake {
            model.setKeepsMacAwake(keepsMacAwake)
        }
        model.finishFirstRun()
        dismissWindow(id: Self.id)
    }
}

private struct StepList: View {
    let step: FirstRunWindow.Step

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                AppIconImage(size: 32)
                Text(verbatim: HavenVariant.current.havenName)
                    .font(.system(size: 17, weight: .bold))
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 18)

            ForEach(FirstRunWindow.Step.allCases, id: \.self) { item in
                HStack(spacing: 8) {
                    marker(for: item)
                    Text(item.title)
                        .font(.system(size: 13, weight: item == step ? .semibold : .regular))
                        .foregroundStyle(item == step ? .primary : .secondary)
                    Spacer()
                }
                .padding(.horizontal, 8)
                .frame(height: 30)
                .background(item == step ? Palette.selectedRow : .clear, in: .rect(cornerRadius: 8))
            }

            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.top, 50)
        .padding(.bottom, 14)
        .frame(maxHeight: .infinity)
        .background(Palette.sidebarBackground, in: .rect(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.boxBorder)
        }
    }

    @ViewBuilder
    private func marker(for item: FirstRunWindow.Step) -> some View {
        if item.rawValue < step.rawValue {
            Image(systemName: "checkmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(Palette.green, in: .circle)
                .accessibilityLabel("Done")
        } else {
            Text("\(item.rawValue)")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(item == step ? Color.white : Color.secondary)
                .frame(width: 18, height: 18)
                .background(item == step ? Palette.primaryButton : Palette.neutralFill, in: .circle)
        }
    }
}

private struct StepHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 22, weight: .bold))
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// The row checks its state each second, because the user gives each permission in System Settings.
private struct PermissionsStep: View {
    @Environment(HavenModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            StepHeader(title: "Allow Haven", subtitle: "macOS asks you to approve these. Haven needs both to work.")

            RowGroup(rowHeight: 44) {
                HStack(spacing: 12) {
                    StepIcon(systemImage: "gearshape.2")
                    Text("Run in the background")
                    Spacer()
                    backgroundState
                }

                HStack(spacing: 12) {
                    StepIcon(systemImage: "folder")
                    Text("Open all files on this Mac")
                    Spacer()
                    filesState
                }
            }
            .font(.system(size: 13))

            VStack(alignment: .leading, spacing: 6) {
                Text("Background: Haven keeps your sessions running when you close its windows. macOS shows this in Login Items.")
                Text("Files: a session can then work in each folder on this Mac. macOS calls this Full Disk Access.")

                if !model.canOpenAllFiles {
                    Text("macOS then asks to quit Haven. Click Quit & Reopen. The setup opens again at this step.")
                }

                if let error = model.daemon.lastError, !model.daemon.isOn {
                    Text(error)
                        .foregroundStyle(Palette.warningText)
                }

                // Without an answer of the background program, the step cannot check the files.
                if model.daemon.isEnabled, model.isOffline {
                    Text("Haven cannot reach its background program. It tries again every 2 seconds.")
                        .foregroundStyle(Palette.warningText)
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .task {
            while !Task.isCancelled {
                model.daemon.refresh()
                await model.checkFileAccess()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    @ViewBuilder
    private var backgroundState: some View {
        if model.daemon.isEnabled {
            AllowedLabel()
        } else if model.daemon.needsApproval {
            Button("Open Login Items") {
                model.daemon.openLoginItemsSettings()
            }
            .buttonStyle(.haven)
        } else {
            Button("Allow…") {
                model.daemon.registerIfNeeded()
            }
            .buttonStyle(.haven)
        }
    }

    @ViewBuilder
    private var filesState: some View {
        if model.canOpenAllFiles {
            AllowedLabel()
        } else {
            Button("Allow…") {
                model.openFileAccessSettings()
            }
            .buttonStyle(.haven)
            .disabled(!model.daemon.isEnabled)
        }
    }
}

private struct AllowedLabel: View {
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 13))
                .foregroundStyle(Palette.green)
            Text("Allowed")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }
}

private struct StepIcon: View {
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 12))
            .foregroundStyle(Palette.accent)
            .frame(width: 26, height: 26)
            .background(Palette.selectedRow, in: .rect(cornerRadius: 7))
            .accessibilityHidden(true)
    }
}

private struct ReadyStep: View {
    @Binding var startAtLogin: Bool
    @Binding var keepsMacAwake: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            StepHeader(title: "Haven is ready", subtitle: "Haven runs in the menu bar. Click the lighthouse icon to see your sessions.")

            RowGroup {
                HStack {
                    Text("Start Haven at login")
                    Spacer()
                    SmallSwitch(label: "Start Haven at login", isOn: $startAtLogin)
                }

                HStack {
                    Text("Keep this Mac awake while sessions run")
                    Spacer()
                    SmallSwitch(label: "Keep this Mac awake while sessions run", isOn: $keepsMacAwake)
                }
            }
            .font(.system(size: 13))

            Text("You can change these later in the settings of Haven.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.greenText)
                Text("Haven made the project \"Home folder\". A session can start there now. You can add more projects in Portal.")
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Palette.greenFill, in: .rect(cornerRadius: 10))
        }
    }
}
