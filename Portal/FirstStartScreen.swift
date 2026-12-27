import SwiftUI

// The screen of the drawing "Home · Mac · First start": Portal has no Haven yet. It fills the
// window. `FirstStart` has the rule for when it shows.
struct FirstStartScreen: View {
    @Environment(MacModel.self) private var mac

    private static let steps = [
        "Install Haven on the Mac that runs your sessions.",
        "Open Haven once. It starts at login after that.",
        "Choose Connect below. For Haven on another Mac, use a pairing code.",
    ]

    var body: some View {
        @Bindable var settings = MacSettings.shared

        VStack(spacing: 20) {
            AppIconImage(name: "PortalIcon", size: 72)
            VStack(spacing: 8) {
                Text("Connect Portal to your Mac")
                    .font(.system(size: 22, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                Text("Portal shows the sessions that run on a Mac with Haven. Haven is a small app that keeps your sessions running.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(Self.steps.enumerated()), id: \.offset) { index, step in
                    HStack(spacing: 12) {
                        Text("\(index + 1)")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Palette.accent)
                            .frame(width: 22, height: 22)
                            .background(Palette.selectedRow, in: Circle())
                        Text(step)
                            .font(.system(size: 13))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(16)
            .background(Palette.groupBackground, in: RoundedRectangle(cornerRadius: 12))
            VStack(spacing: 12) {
                Button {
                    mac.connectToTheHavenOnThisMac()
                } label: {
                    HStack(spacing: 8) {
                        Icon(.link, size: 15)
                        Text("Connect to Haven on this Mac")
                    }
                }
                .buttonStyle(RoundMainButtonStyle(sidePadding: 20))
                Button("Pair with another Mac") {
                    mac.addsAHaven = true
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Palette.accent)
                .buttonStyle(.plain)
            }
            VStack(spacing: 8) {
                SettingsSwitch(label: "Send crash reports", isOn: $settings.sendsCrashReports)
                SettingsHint("A crash report helps to fix a problem. It contains no text from your sessions.")
                    .multilineTextAlignment(.center)
            }
            .padding(.top, 8)
        }
        .frame(width: 440)
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WindowDragArea())
        .onAppear {
            settings.knowsAboutCrashReports = true
        }
    }
}
