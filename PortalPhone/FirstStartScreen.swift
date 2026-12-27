import SwiftUI

// The screen before Portal is paired with a Haven.
struct FirstStartScreen: View {
    static let installPage = URL(string: "https://github.com/PortalAndHaven/portal-and-haven")

    let scan: () -> Void
    @Environment(\.openURL) private var openURL
    // The sizes of the drawing "Home · iPad · First start".
    @Environment(\.isAWideWindowOfTheIPad) private var isLarge
    @Environment(PhoneSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings

        CenteredScroll {
            VStack(spacing: isLarge ? 26 : 24) {
                AppIconImage(name: "PortalIcon", size: isLarge ? 96 : 84)

                VStack(spacing: 8) {
                    Text("Connect Portal to your Mac")
                        .font(.system(size: isLarge ? 30 : 26, weight: .bold))
                        .multilineTextAlignment(.center)
                    Text("Portal shows the sessions that run on a Mac with Haven. Haven is a small app that keeps your sessions running.")
                        .font(.system(size: isLarge ? 17 : 16))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                NumberedSteps(steps: [
                    "Install Haven on the Mac that runs your sessions.",
                    "Open Haven and choose Add a device.",
                    "Scan the QR code that Haven shows.",
                ], isLarge: isLarge)

                VStack(spacing: 12) {
                    MainButton(title: "Scan QR code", icon: .scanQrCode, iconSize: isLarge ? 19 : 18, isLarge: isLarge, action: scan)
                    Button("How to install Haven") {
                        if let page = Self.installPage {
                            openURL(page)
                        }
                    }
                    .font(.system(size: isLarge ? 17 : 16, weight: .medium))
                    .foregroundStyle(Palette.accent)
                    .buttonStyle(.plain)
                }

                VStack(spacing: 8) {
                    ListCard {
                        SwitchRow(label: "Send crash reports", isOn: $settings.sendsCrashReports)
                    }
                    GroupHint(text: "A crash report helps to fix a problem. It contains no text from your sessions.")
                        .padding(.horizontal, 16)
                }
            }
            .frame(maxWidth: isLarge ? 480 : nil)
            .padding(.horizontal, isLarge ? 0 : 24)
            .padding(.bottom, isLarge ? 0 : 40)
        }
        .background(Palette.listBackground)
    }
}
