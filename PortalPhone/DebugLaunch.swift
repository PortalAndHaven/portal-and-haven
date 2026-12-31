#if DEBUG
import Foundation
import HavenClient
import HavenCore
import HavenLink
import HavenWire

// The launch arguments of a debug build. They show a screen of Portal in the simulator without a
// tap, for a check with `simctl launch` and `simctl io screenshot`. A release build has none.
//
// --pair-link <link>      starts a pairing with the link of a QR code of Haven Dev.
// --pairing-step <name>   shows "Add a Haven" in one state without a pairing: scan, connects,
//                         confirm, confirm-older, confirm-shared, done, done-shared, too-old, no-code,
//                         not-reachable, not-confirmed, connection-closed, different-mac, own-haven
//                         or other.
// --ask-link <link>       shows the question of a pairing link from outside Portal.
// --tab <name>            starts at the tab sessions, havens or settings.
// --screen <name>         opens one screen: session (the first session), new-session, haven
//                         (the first Haven), colors-and-font (the setting of the first Haven),
//                         text-size (the setting of the text size), orientation (the setting of
//                         the screen orientation) or keys (the setting of the row of keys).
// --colors-and-font <choice>
//                         with --sample-sessions: starts with portal_dark or portal_light.
//                         add-project opens the sheet "Add project".
// --session-name <name>   with --screen session: opens the session with this name or this id.
// --project-name <name>   with --screen new-session: chooses this project. With --ask-project:
//                         the project of the question. Without it, that is the first project.
// --folder <path>         with --screen add-project: opens this folder of the Mac.
// --choose-folder <name>  with --screen add-project: chooses this folder in the open folder.
// --ask <name>            with --screen session: shows one question or sheet after 2 seconds:
//                         end, rename, rename-empty, new-group (the sheet of "New group…" of the
//                         menu "Move to"), link, problem or other-problem (a failed request of a
//                         different Haven).
// --ask-project <name>    shows one sheet or question about a project in the list of sessions:
//                         rename, remove or remove-active.
// --ask-group <name>      the same for the first group of a project (--project-name or the
//                         first project with a group): open (the screen of the group),
//                         new-group, rename, remove or remove-active.
// --sample-haven <place>  adds a Haven "Mac mini" that no address reaches, as the first or the
//                         second Haven. Portal does not keep it. With both and the sample
//                         sessions, it also adds a Haven "MacBook Pro" that is offline.
// --sample-address <ip>   the address of that Haven. An unused address of the own network keeps
//                         Portal at "Connecting…" for some seconds.
// --refuse-after <seconds>  the Haven of the demo refuses this device so many seconds after the demo
//                         opened, as after a removal of the device in Haven.
// --stay-connecting, --stay-empty and --sample-sessions <name>: see PortalModel. The sample
//                         sessions need a Haven, for example --sample-haven first.
// --turn <list>           turns the screen, for example landscape,portrait: the first turn after
//                         8 seconds and each next turn 6 seconds later. The words hide and show
//                         in the list close and open the keyboard. The word bar does the swipe
//                         that shows the title bar in landscape. The word key types one key.
//                         The words set-automatic, set-portrait and set-landscape choose the
//                         setting "Screen orientation". The app keeps that choice.
//                         The argument -phoneScreenOrientation landscape starts the app on its side.
// --no-keyboard           opens a session without the keyboard.
// --no-projects           shows the list of sessions as for a Haven without a project.
// --type <text>           types the text in the session after 3 seconds. "\n" is Return.
// --press <keys>          presses ready keys of the row after the text, for example escape,up,up.
// --then-type <text>      types this text after the keys, for example c after control.
// --start <template>      with --screen new-session: starts a session at once. The template is
//                         terminal or claude.
// --template-name <name>  with --screen new-session: chooses this template.
// --template-values <a|b> the values of that template, in the order of its variables.
// --templates <screen>    with --screen new-session: opens a screen of the templates: list,
//                         edit (the template of --template-name) or new.
// --template-part <part>  with --templates edit: opens the screen of the project (project),
//                         the question "Delete ...?" (delete) or the variable with this number.
// --template-order by-hand  with --templates list: chooses "In my own order".
// --owner-check <kind>    Portal acts as on an iPhone with face-id, touch-id, passcode or none.
//                         iOS then asks nothing. The answer comes after 2 seconds. With a kind
//                         other than none and a paired Haven, Portal starts locked.
// --owner-answer <answer> the answer of that check: yes or no. Without it, the answer is no.
// --reach-problem <name>  the reason that Portal gives for a Haven that does not answer:
//                         vpn-off, vpn-on, same-range or no-network. Without it, the network
//                         connections of the simulator decide. Those are the ones of the Mac.
// --sample-devices        with --screen haven: shows an iPhone, an iPad and a MacBook Pro as the
//                         devices of the Haven.
// --ask-device <name>     with --screen haven: shows one question after 2 seconds: remove (for
//                         the second device) or no-passcode.
// --sample-notifications <state>  shows the notifications of the settings in one state:
//                         allowed, refused, not-asked, no-account (this iPhone has no iCloud
//                         account) or not-reached (iCloud does not change a switch). Portal
//                         then asks iOS and iCloud nothing, and the switches change a list in
//                         memory.
// --show-file <path>      shows this file of the Mac in the viewer, with no session.
// --file-line <number>    with --show-file: the line of the path.
// --file-text             with --show-file: shows "Text" and not "Preview".
// --page-internet         with --show-file: turns the internet on for the page in an HTML file.
enum DebugLaunch {
    static let fileToShow = value(after: "--show-file").map { URL(filePath: $0) }
    static let lineOfTheFile = value(after: "--file-line").flatMap(Int.init)
    static let showsTheTextOfTheFile = CommandLine.arguments.contains("--file-text")
    static let turnsTheInternetOn = CommandLine.arguments.contains("--page-internet")
    static let sampleNotifications = value(after: "--sample-notifications").flatMap(SampleNotifications.init(rawValue:))
    static let textAfterTheKeys = value(after: "--then-type")?.replacingOccurrences(of: "\\n", with: "\n")
    static let templateToStart = value(after: "--start")
    static let templateName = value(after: "--template-name")
    static let templatePart = value(after: "--template-part")
    static let templateOrder = value(after: "--template-order")
    // The values by the number of their variable, when the numbers of the template are 1, 2
    // and so on.
    static let templateValues: [Int: String] = {
        guard let argument = value(after: "--template-values") else {
            return [:]
        }
        let values = argument.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        return Dictionary(uniqueKeysWithValues: values.enumerated().map { ($0.offset + 1, $0.element) })
    }()

    // The screens that "New session" shows for --templates.
    static func templateRoute(in templates: TemplateList?) -> [TemplateRoute]? {
        switch value(after: "--templates") {
        case "list":
            return [.templates]
        case "new":
            return [.templates, .newTemplate]
        case "edit":
            guard let template = templates?.templates.first(where: { $0.name == templateName }) else {
                return nil
            }
            return [.templates, .template(template.id)]
        default:
            return nil
        }
    }
    static let pairLink = value(after: "--pair-link").flatMap(URL.init(string:))
    static let askLink = value(after: "--ask-link").flatMap(URL.init(string:))
    static let tab = value(after: "--tab")
    static let screen = value(after: "--screen")
    static let sessionName = value(after: "--session-name")
    static let projectName = value(after: "--project-name")
    static let question = value(after: "--ask")
    static let projectQuestion = value(after: "--ask-project")
    static let groupQuestion = value(after: "--ask-group")
    static let folder = value(after: "--folder")
    static let folderToChoose = value(after: "--choose-folder")
    static let sampleHaven = value(after: "--sample-haven")
    static let secondsUntilARefusal = value(after: "--refuse-after").flatMap(Double.init)
    static let sampleAddress = value(after: "--sample-address")
    static let turns = (value(after: "--turn") ?? "").split(separator: ",").map(String.init)
    static let terminalRequest = Notification.Name("portal-debug-terminal")
    static let terminalRequests = ["hide", "show", "bar", "key"]
    static let reachProblem: ReachProblem? = switch value(after: "--reach-problem") {
    case "vpn-off": .vpnOff
    case "vpn-on": .vpnOn
    case "same-range": .sameRange
    case "no-network": .noNetwork
    default: nil
    }
    static let deviceQuestion = value(after: "--ask-device")
    static let showsSampleDevices = CommandLine.arguments.contains("--sample-devices")
    static let ownerAnswer: OwnerCheck.Answer = value(after: "--owner-answer") == "yes" ? .confirmed : .refused
    static let ownerCheck: OwnerCheck? = switch value(after: "--owner-check") {
    case "face-id": .faceID
    case "touch-id": .touchID
    case "passcode": .passcode
    case "none": .notPossible
    default: nil
    }
    static let opensNoKeyboard = CommandLine.arguments.contains("--no-keyboard")
    static let showsNoProjects = CommandLine.arguments.contains("--no-projects")
    static let textToType = value(after: "--type")?.replacingOccurrences(of: "\\n", with: "\n")
    static let keysToPress = (value(after: "--press") ?? "").split(separator: ",").compactMap { ReadyKey(rawValue: String($0)).map(RowKey.ready) }

    private static func sharedHaven(named name: String) -> PairedHaven {
        var haven = PairedHaven(id: UUID(), name: name, addresses: [], port: 42837)
        haven.onlyShares = true
        return haven
    }

    static let pairingStep: PairingStep? = {
        let haven = "MacBook Pro"
        return switch value(after: "--pairing-step") {
        case "connects": .connects(haven: haven)
        case "confirm": .waitsForTheMac(haven: haven, checkNumber: CheckNumber(rawValue: "48219375"))
        case "confirm-older": .waitsForTheMac(haven: haven, checkNumber: nil)
        case "confirm-shared": .waitsForTheMac(haven: haven, checkNumber: CheckNumber(rawValue: "48219375"), isShared: true)
        case "done": .done(PairedHaven(id: UUID(), name: haven, addresses: [], port: 42837))
        case "done-shared": .done(sharedHaven(named: haven))
        case "too-old": .failed(.codeTooOld(haven: haven))
        case "no-code": .failed(.notACodeOfHaven)
        case "not-reachable": .failed(.notReachable(haven: haven))
        case "not-confirmed": .failed(.notConfirmed(haven: haven, reason: "This device wasn't confirmed on the Mac."))
        case "connection-closed": .failed(.connectionClosed(haven: haven))
        case "different-mac": .failed(.pairedWithADifferentMac(haven: haven))
        case "own-haven": .failed(.isTheHavenOfTheUser(haven: haven))
        case "other": .failed(.other(HavenRequestError.offline.localizedDescription))
        default: nil
        }
    }()

    static var showsPairing: Bool {
        pairLink != nil || askLink != nil || value(after: "--pairing-step") != nil
    }

    private static func value(after name: String) -> String? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else {
            return nil
        }
        return arguments[index + 1]
    }
}
#endif
