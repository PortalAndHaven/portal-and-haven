import HavenCore
import SwiftUI

@main
struct PortalApp: App {
    var body: some Scene {
        Window(HavenVariant.current.portalName, id: "main") {
            VStack(spacing: 8) {
                Text(HavenVariant.current.portalName)
                    .font(.title)

                Text("No session is open.")
                    .foregroundStyle(.secondary)
            }
            .frame(minWidth: 480, minHeight: 320)
        }
    }
}
