import Foundation
import HavenCore
import Observation
import os
import ServiceManagement

// One item of Haven in Login Items of macOS. The daemon item is the launchd job of havend, which
// the build puts in the app bundle. The login item opens the Haven app at login. The menu bar
// icon is then there. The daemon starts at login with or without it. The lid helper keeps a closed
// MacBook awake. It runs as an administrator, so macOS waits for the approval of the user.
@Observable
final class BackgroundService {
    private let service: SMAppService
    // The name of the launchd job of the user. Only the daemon has one.
    private let label: String?

    private(set) var status: SMAppService.Status
    private(set) var lastError: String?

    static func daemon() -> BackgroundService {
        BackgroundService(service: .agent(plistName: "\(HavenIdentifiers.daemon).plist"), label: HavenIdentifiers.daemon)
    }

    static func login() -> BackgroundService {
        BackgroundService(service: .mainApp, label: nil)
    }

    static func lidHelper() -> BackgroundService {
        BackgroundService(service: .daemon(plistName: "\(HavenIdentifiers.helper).plist"), label: nil)
    }

    private init(service: SMAppService, label: String?) {
        self.service = service
        self.label = label
        status = service.status
        #if DEBUG
        if let sample = DebugLaunch.sampleLoginItemStatus {
            status = sample
            lastError = DebugLaunch.sampleLoginItemError
        }
        #endif
    }

    var isEnabled: Bool {
        status == .enabled
    }

    // The user turned Haven off in Login Items, or did not turn on the lid helper yet. Only the user
    // can do that.
    var needsApproval: Bool {
        status == .requiresApproval
    }

    // An item that waits for approval counts as on. The user then turns it on in System Settings.
    var isOn: Bool {
        isEnabled || needsApproval
    }

    func registerIfNeeded() {
        #if DEBUG
        guard DebugLaunch.sampleLoginItemStatus == nil else {
            return
        }
        #endif
        status = service.status

        #if DEBUG
        renewLaunchRecordAfterABuild()
        #endif

        guard !isOn else {
            return
        }
        setOn(true)
    }

    // False when macOS did not take the change.
    @discardableResult
    func setOn(_ on: Bool) -> Bool {
        defer { status = service.status }
        do {
            if on {
                try service.register()
                if let launchJobFile {
                    UserDefaults.standard.set(launchJobFile, forKey: Self.registeredFileKey)
                }
            } else {
                try service.unregister()
            }
            lastError = nil
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    // The user can change the approval in System Settings while Haven runs.
    func refresh() {
        #if DEBUG
        guard DebugLaunch.sampleLoginItemStatus == nil else {
            return
        }
        #endif
        let current = service.status

        if current != status {
            status = current
        }
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    // Stops havend and lets macOS start it again. Each session continues, because a session lives
    // in a keeper of its own. The window of the app must not wait for launchctl.
    func restart() async {
        guard let label else {
            return
        }
        if needsANewRegistration, await registerAgain() {
            return
        }
        let job = "gui/\(getuid())/\(label)"
        _ = await Task.detached { Self.launchctl(["kickstart", "-k", job]) }.value
    }

    // MARK: - A new file of the launchd job

    private static let registeredFileKey = "registeredLaunchJob"
    private static let mostTriesToRegister = 5

    // The settings of the job of havend, such as its priority.
    private var launchJobFile: Data? {
        label.flatMap { try? Data(contentsOf: Bundle.main.bundleURL.appending(path: "Contents/Library/LaunchAgents/\($0).plist")) }
    }

    // macOS reads this file only at the registration. After an update with a different file, a plain
    // new start of havend keeps the old settings until the next login.
    var needsANewRegistration: Bool {
        #if DEBUG
        guard DebugLaunch.sampleLoginItemStatus == nil else {
            return false
        }
        #endif
        guard !registrationIsGone else {
            return true
        }
        guard isEnabled, let launchJobFile else {
            return false
        }
        return launchJobFile != UserDefaults.standard.data(forKey: Self.registeredFileKey)
    }

    // True after this app removed the old registration and macOS did not take the new one yet.
    private var registrationIsGone = false
    private var isRegistering = false

    // The old havend stops here, and macOS starts the new one. Each session continues.
    func renewTheRegistration() async {
        guard needsANewRegistration else {
            return
        }
        _ = await registerAgain()
    }

    // Without a registration havend does not run at all. macOS can refuse the new one for a moment,
    // while it still removes the old one. False when the old registration is still there.
    private func registerAgain() async -> Bool {
        guard !isRegistering else {
            return true
        }
        isRegistering = true
        defer { isRegistering = false }
        if !registrationIsGone {
            do {
                try await service.unregister()
            } catch {
                return false
            }
            registrationIsGone = true
        }
        for _ in 0..<Self.mostTriesToRegister {
            // With an approval that waits, macOS knows the job, and only the user can go on.
            guard !setOn(true), !needsApproval else {
                registrationIsGone = false
                break
            }
            try? await Task.sleep(for: .seconds(1))
        }
        return true
    }

    private nonisolated static func launchctl(_ arguments: [String]) -> String? {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(filePath: "/bin/launchctl")
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        guard (try? ProcessStarts.withLock { try process.run() }) != nil else {
            return nil
        }

        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return text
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
        guard let label, status == .enabled else {
            return
        }
        guard let text = Self.launchctl(["print", "gui/\(getuid())/\(label)"]) else {
            return
        }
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
}
