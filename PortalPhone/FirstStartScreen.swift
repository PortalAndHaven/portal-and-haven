import SwiftUI

// The screen before Portal is paired with a Haven.
struct FirstStartScreen: View {
    static let installPage = URL(string: "https://github.com/PortalAndHaven/portal-and-haven")

    let scan: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        CenteredScroll {
            VStack(spacing: 24) {
                AppIconImage(name: "PortalIcon", size: 84)

                VStack(spacing: 8) {
                    Text("Connect Portal to your Mac")
                        .font(.system(size: 26, weight: .bold))
                        .multilineTextAlignment(.center)
                    Text("Portal shows the sessions that run on a Mac with Haven. Haven is a small app that keeps your sessions running.")
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                NumberedSteps(steps: [
                    "Install Haven on the Mac that runs your sessions.",
                    "Open Haven and choose Add a device.",
                    "Scan the QR code that Haven shows.",
                ])

                VStack(spacing: 12) {
                    MainButton(title: "Scan QR code", symbol: "qrcode.viewfinder", action: scan)
                    Button("How to install Haven") {
                        if let page = Self.installPage {
                            openURL(page)
                        }
                    }
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Palette.accent)
                    .buttonStyle(.plain)
                    .padding(.vertical, 6)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 40)
        }
        .background(Palette.listBackground)
    }
}
