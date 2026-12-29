import AppKit
import HavenClient
import HavenCore
import HavenLink
import SwiftUI

// "New session" with the setting of the same name. With "Ask every time" it opens the window "New
// session". With a template, the session starts at once, and the key Option opens the window.
extension MacModel {
    // The templates of each Haven in the order of the sidebar.
    private var templatesOfEachHaven: [TemplateList?] {
        ownSlots.map { portal($0)?.templates }
    }

    // What the menu of the setting offers. A template on a Haven that did not connect yet stays in
    // the menu while it is the choice.
    var newSessionChoices: [NewSessionChoice] {
        let offered = NewSessionChoice.offered(by: templatesOfEachHaven)
        guard let shown = shownNewSessionChoice, !offered.contains(shown) else {
            return offered
        }
        return offered + [shown]
    }

    var shownNewSessionChoice: NewSessionChoice? {
        MacSettings.shared.newSessionChoice?.shown(for: templatesOfEachHaven)
    }

    // True when "New session" starts a session with no window. Its button and its menu items then
    // have no "…". `slot` is nil for a place that is not of one Haven, such as the round "+".
    func startsANewSessionAtOnce(in slot: HavenSlot? = nil) -> Bool {
        sessionThatStartsAtOnce(in: slot) != nil
    }

    // `asks` opens the window also when a session could start at once.
    func newSession(in slot: HavenSlot? = nil, project: UUID? = nil, group: UUID? = nil, asks: Bool = false) {
        guard !lock.isLocked else {
            return
        }
        guard !asks, let (place, start) = sessionThatStartsAtOnce(in: slot, project: project, group: group), let portal = portal(place.haven) else {
            let slot = slot ?? slotForANewSession
            portal(slot)?.sheet = .newSession(project: project, group: group, template: chosenStart(on: slot)?.id)
            return
        }
        // A sheet or a question is about something else.
        guard sheet == nil else {
            return
        }
        // The window shows the new session when Haven started it.
        showTheSessionsOf(place.haven)
        portal.startSession(in: place.project, group: place.group, program: start.program, tool: start.tool, text: start.text(with: [:]))
    }

    // The place that the user clicked counts. Without one, the fixed project of the template
    // counts, and then the place next to the session that the window shows.
    private func sessionThatStartsAtOnce(in slot: HavenSlot?, project: UUID? = nil, group: UUID? = nil) -> (place: NewTerminalPlace<HavenSlot>, start: StartTemplate)? {
        guard let next = placeOfANewTerminal(on: slot), let start = chosenStart(on: next.haven), start.variables.isEmpty else {
            return nil
        }
        if let project {
            return (NewTerminalPlace(haven: next.haven, project: project, group: group), start)
        }
        guard let snapshot = portal(next.haven)?.snapshot else {
            return nil
        }
        return (next.place(of: start.template, in: snapshot), start)
    }

    // The chosen template on this Haven. Nil with "Ask every time", and when the Haven does not
    // have the template.
    private func chosenStart(on slot: HavenSlot) -> StartTemplate? {
        let templates = portal(slot)?.templates
        let choice = MacSettings.shared.newSessionChoice
        return switch choice {
        case nil: nil
        case .terminal: .terminal
        case .claudeCode: .claudeCode
        case .tool(let tool): templates?.tools?.first { $0.id == tool.id }.map(StartTemplate.tool)
        case .ofTheUser: choice?.template(in: templates).map { StartTemplate.ofTheUser($0, in: templates) }
        }
    }
}

// The item "New session" of a right-click menu. The drawings are "Project · Mac · Menu" and
// "Project · Mac · Menu · New session starts at once".
struct NewSessionItem: View {
    @Environment(MacModel.self) private var mac
    let slot: HavenSlot
    var project: UUID?
    var group: UUID?

    var body: some View {
        Steady(for: mac.startsANewSessionAtOnce(in: slot)) { startsAtOnce in
            if startsAtOnce {
                Button("New session") { mac.newSession(in: slot, project: project, group: group) }
                    .modifierKeyAlternate(.option) { asksItem }
            } else {
                asksItem
            }
        }
    }

    private var asksItem: some View {
        Button("New session…") { mac.newSession(in: slot, project: project, group: group, asks: true) }
    }
}

// The button "New session" in the middle of a window with no session.
struct NewSessionButton: View {
    @Environment(MacModel.self) private var mac
    var slot: HavenSlot?

    var body: some View {
        Button {
            mac.newSession(in: slot, asks: NSEvent.modifierFlags.contains(.option))
        } label: {
            HStack(spacing: 6) {
                Icon(.plus, size: 13)
                Text(mac.startsANewSessionAtOnce(in: slot) ? "New session" : "New session…")
            }
        }
        .buttonStyle(PortalButtonStyle(kind: .main))
    }
}
