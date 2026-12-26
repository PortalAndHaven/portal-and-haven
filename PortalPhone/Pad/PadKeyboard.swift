import Observation
import UIKit

// The part of the window that the keyboard and the row of keys cover. The sidebar and the session
// end above it, as in the drawing "Session · iPad · Keyboard". With a hardware keyboard, iOS shows
// only the row of keys, and that row counts too.
@Observable
final class PadKeyboard {
    static let shared = PadKeyboard()

    private(set) var covered: CGFloat = 0
    // The row of keys of the terminal on the screen. iOS puts it at the top of the keyboard.
    @ObservationIgnored weak var keyRow: UIView?
    @ObservationIgnored private var announced: CGRect?
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []

    private init() {
        let names = [
            UIResponder.keyboardWillChangeFrameNotification,
            UIResponder.keyboardDidChangeFrameNotification,
            UIResponder.keyboardWillHideNotification,
        ]
        observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let hides = name == UIResponder.keyboardWillHideNotification
                let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
                MainActor.assumeIsolated {
                    self?.announced = hides ? nil : frame
                    self?.check()
                    self?.checkAfterTheAnimation()
                }
            }
        }
    }

    // The row of keys has its final parent only after the animation.
    private func checkAfterTheAnimation() {
        for wait in [0.1, 0.6] {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                self?.check()
            }
        }
    }

    private func check() {
        let now = announced.map(height) ?? 0
        #if DEBUG
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        DebugLog.write("pad keyboard: announced \(announced.map { "\($0)" } ?? "none"), covered \(now), row's parent \(keyRow?.superview.map { "\($0.bounds)" } ?? "none"), window \(window.map { "\($0.bounds) safe area \($0.safeAreaInsets)" } ?? "none"), root \(window?.rootViewController.map { "\($0.view.frame) safe area \($0.view.safeAreaInsets)" } ?? "none")")
        #endif
        if now != covered {
            covered = now
        }
    }

    // The user can move the small keyboard of the iPad to each place. It then covers a part of the
    // window and pushes nothing away.
    private func height(coveredBy frame: CGRect) -> CGFloat {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) ?? windows.first else {
            return 0
        }
        let inTheWindow = window.convert(frame, from: window.screen.coordinateSpace)
        guard inTheWindow.maxY >= window.bounds.maxY - 1, inTheWindow.width >= window.bounds.width - 1 else {
            return 0
        }
        let announcedHeight = max(0, window.bounds.maxY - inTheWindow.minY)
        // The frame of iOS has some empty points above the row of keys. The parent of the row is as
        // high as the row and the keyboard together.
        guard let keyRow, keyRow.window != nil, let keyboard = keyRow.superview, keyboard.bounds.height >= keyRow.bounds.height else {
            return announcedHeight
        }
        return min(announcedHeight, keyboard.bounds.height)
    }
}
