import Foundation
import HavenClient
import HavenCore
import HavenLink
import os

// The requests of the haven tool to Portal for the Mac. The tool reaches a Haven on a different Mac
// through Portal, and it shows and changes the settings of Portal. See `PortalServer`.
final class ToolRequests {
    static let shared = ToolRequests()

    private static let log = Logger(subsystem: HavenIdentifiers.portal, category: "tool-requests")

    private var server: PortalServer?

    // Portal calls this one time, at its start.
    func follow(_ mac: MacModel) {
        let server = PortalServer(answers: PortalServer.Answers(
            havens: { try await mac.havensForTheTool() },
            settings: { await mac.settingsForTheTool },
            change: { try await mac.take($0) }
        ))
        mac.lock.atEachLock { [weak mac] in
            if mac?.lock.letsTheToolReachOtherMacs != true {
                server.closeOpenHavens()
            }
        }
        do {
            try server.start()
            self.server = server
        } catch {
            Self.log.error("The haven tool cannot reach Portal: \(error.localizedDescription, privacy: .public)")
        }
    }
}

private extension MacModel {
    // The tool reaches the Haven on this Mac by itself. A person shares a session with this user, and not
    // with the AI tools of this user.
    func havensForTheTool() throws -> [PortalServer.Haven] {
        guard lock.letsTheToolReachOtherMacs else {
            throw HavenRequestError.failed("Portal is locked, so your other Macs can't be reached. Unlock Portal and try again. To allow this while Portal is locked, turn on \"Let the haven command reach other Macs while locked\" in Portal's settings.")
        }
        return ownSlots.compactMap { slot in
            guard case .paired(let id) = slot, let portal = portal(slot) else {
                return nil
            }
            return PortalServer.Haven(
                haven: LinkedHaven(id: id, name: name(of: slot), isConnected: portal.isConnected),
                route: portal.route
            )
        }
    }

    var settingsForTheTool: PortalSettings {
        let settings = MacSettings.shared
        return PortalSettings(
            newSession: shownNewSessionChoice?.name,
            newSessionChoices: newSessionChoices.map(\.name),
            notifiesWhenASessionNeedsInput: settings.notifiesWhenASessionNeedsInput,
            notifiesWhenASessionIsDone: settings.notifiesWhenASessionIsDone,
            namesTheHaven: settings.namesTheHaven,
            locksPortal: settings.locksPortal && MacOwnerCheck.ofThisMac != .notPossible,
            sendsCrashReports: settings.sendsCrashReports,
            textSize: Double(shownTextSize)
        )
    }

    // Portal checks each value before it changes the first one. So a change that it does not take
    // changes nothing.
    func take(_ sent: SentPortalSettings) async throws {
        let newSession = try sent.newSession.map(newSessionChoice(named:))
        if let size = sent.textSize, !SentPortalSettings.textSizes.contains(size) {
            let sizes = SentPortalSettings.textSizes
            throw HavenRequestError.failed("The text size can be from \(Int(sizes.lowerBound)) to \(Int(sizes.upperBound)).")
        }
        // An AI tool can run the haven tool, and the user decides if Portal sends something.
        guard sent.sendsCrashReports != true || settingsForTheTool.sendsCrashReports else {
            throw HavenRequestError.failed("You can turn on the crash reports only in Portal's settings.")
        }
        if let locks = sent.locksPortal, locks != settingsForTheTool.locksPortal {
            try await changeTheLock(to: locks)
        }

        let settings = MacSettings.shared
        if let newSession {
            settings.newSessionChoice = newSession
        }
        if let isOn = sent.notifiesWhenASessionNeedsInput {
            settings.notifiesWhenASessionNeedsInput = isOn
        }
        if let isOn = sent.notifiesWhenASessionIsDone {
            settings.notifiesWhenASessionIsDone = isOn
        }
        if let isOn = sent.namesTheHaven {
            settings.namesTheHaven = isOn
        }
        if let isOn = sent.sendsCrashReports {
            settings.sendsCrashReports = isOn
        }
        if let size = sent.textSize {
            setTextSize(Float(size))
        }
    }

    // The inner nil is "Ask every time".
    private func newSessionChoice(named name: String) throws -> NewSessionChoice? {
        if name.caseInsensitiveCompare(SentPortalSettings.asksEveryTime) == .orderedSame {
            return nil
        }
        let choices = newSessionChoices
        guard let choice = choices.first(where: { $0.name == name }) ?? choices.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            let names = [SentPortalSettings.asksEveryTime] + choices.map(\.name)
            throw HavenRequestError.failed("A new session can't start with \"\(name)\". Choose one of these: \(names.joined(separator: ", ")).")
        }
        return choice
    }

    // The same check as the switch in the settings window.
    private func changeTheLock(to locks: Bool) async throws {
        guard MacOwnerCheck.ofThisMac != .notPossible else {
            throw HavenRequestError.failed("To lock Portal, set a password on this Mac first.")
        }
        guard await lock.changeTheSetting(to: locks) else {
            throw HavenRequestError.failed("The lock of Portal didn't change, because nobody confirmed it on this Mac.")
        }
    }
}
