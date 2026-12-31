import SwiftUI
import UIKit

// The screen of the iPhone stays on while Portal has a reason for it: iOS then does not dim it and
// does not lock the iPhone. iOS looks at this only for the app in front. So with Portal in the
// background, the iPhone goes to sleep as always.
@MainActor
enum ScreenAwake {
    enum Reason: Hashable {
        // A pairing waits for the user at the Mac. A locked iPhone breaks its connection.
        case pairing
        // A view that shows, by the id of the view. A new session screen can appear before the
        // old one is gone.
        case view(UUID)
    }

    private static var reasons: Set<Reason> = []

    static func set(_ reason: Reason, _ applies: Bool) {
        if applies {
            reasons.insert(reason)
        } else {
            reasons.remove(reason)
        }
        UIApplication.shared.isIdleTimerDisabled = !reasons.isEmpty
        #if DEBUG
        DebugLog.write("screen stays on: \(UIApplication.shared.isIdleTimerDisabled)")
        #endif
    }
}

extension View {
    // Keeps the screen on while this view shows and the condition is true.
    func keepsTheScreenOn(while condition: Bool) -> some View {
        modifier(KeepsTheScreenOn(condition: condition))
    }

    // Calls `start` when this view shows and the condition is true, and `end` when one of the two
    // is over.
    func whileItShows(and condition: Bool, start: @escaping () -> Void, end: @escaping () -> Void) -> some View {
        modifier(WhileItShows(condition: condition, start: start, end: end))
    }
}

private struct KeepsTheScreenOn: ViewModifier {
    let condition: Bool
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content.whileItShows(and: condition) {
            ScreenAwake.set(.view(id), true)
        } end: {
            ScreenAwake.set(.view(id), false)
        }
    }
}

private struct WhileItShows: ViewModifier {
    let condition: Bool
    let start: () -> Void
    let end: () -> Void
    @State private var isShown = false
    @State private var hasStarted = false

    func body(content: Content) -> some View {
        content
            .onAppear { isShown = true }
            .onDisappear {
                isShown = false
                // A view that is gone gets no change of its state.
                change(to: false)
            }
            .onChange(of: isShown && condition) { _, applies in
                change(to: applies)
            }
    }

    private func change(to applies: Bool) {
        guard applies != hasStarted else {
            return
        }
        hasStarted = applies
        applies ? start() : end()
    }
}
