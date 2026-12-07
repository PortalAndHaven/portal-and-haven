#if DEBUG
import Foundation

// Launch arguments of Haven Dev for a check of the look without a click of a person:
//
// --panel-window   shows the menu bar panel in a normal window. A program cannot open the real
//                  panel without a mouse click. A click takes the pointer of the user.
// --ready-step     starts the first run at the step Ready, also without the permissions.
enum DebugLaunch {
    static let panelWindowID = "panel-check"

    static var showsPanelWindow: Bool {
        CommandLine.arguments.contains("--panel-window")
    }

    static var startsAtReadyStep: Bool {
        CommandLine.arguments.contains("--ready-step")
    }
}
#endif
