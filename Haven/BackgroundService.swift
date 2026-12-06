import Foundation
import HavenCore
import Observation
import os
import ServiceManagement

// Registers the launchd job of havend, which the build puts in the app bundle. macOS asks for an
// approval only when the user turned Haven off in Login Items.
@Observable
final class BackgroundService {
    private let service = SMAppService.agent(plistName: "\(HavenIdentifiers.daemon).plist")

    private(set) var status: SMAppService.Status = .notRegistered
    private(set) var lastError: String?

    var needsApproval: Bool {
        status == .requiresApproval
    }

    var summary: String {
        switch status {
        case .enabled: "Background service is on"
        case .requiresApproval: "Background service needs approval in System Settings"
        case .notRegistered: lastError.map { "Background service is off: \($0)" } ?? "Background service is off"
        case .notFound: "Background service is missing from the app"
        @unknown default: "Background service state is unknown"
        }
    }

    func registerIfNeeded() {
        status = service.status

        #if DEBUG
        renewLaunchRecordAfterABuild()
        #endif

        guard status != .enabled, status != .requiresApproval else {
            return
        }

        do {
            try service.register()
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }

        status = service.status
    }

    #if DEBUG
    // The launch record of havend can hold the code hash of the build that macOS registered. After
    // the next build of Haven Dev macOS then refuses each start of havend ("needs LWCR update",
    // exit 78). A toggle in Login Items does not help. The same happens when a copy of Haven Dev
    // in a different folder registered havend and that copy is gone.
    //
    // A new registration writes the record of this build. A release build has one place and the
    // stable signature of the team. So it does not need this.
    private func renewLaunchRecordAfterABuild() {
        guard status == .enabled else {
            return
        }

        let process = Process()
        let output = Pipe()
        process.executableURL = URL(filePath: "/bin/launchctl")
        process.arguments = ["print", "gui/\(getuid())/\(HavenIdentifiers.daemon)"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        guard (try? process.run()) != nil else {
            return
        }

        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()

        guard text.contains("spawn failed"), text.contains("needs LWCR update") || text.contains("last exit code = 78") else {
            return
        }

        Logger(subsystem: HavenIdentifiers.haven, category: "background")
            .notice("Haven Dev registers havend again, because macOS kept the launch record of an older build")
        try? service.unregister()
        try? service.register()
        status = service.status
    }
    #endif

    func refresh() {
        let current = service.status

        if current != status {
            status = current
        }
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
