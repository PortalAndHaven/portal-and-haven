import Observation
import SwiftUI
import UIKit

// The part of a window that the keyboard and the row of keys cover. The sidebar and the session
// end above it, as in the drawing "Session · iPad · Keyboard". With a hardware keyboard, iOS shows
// only the row of keys, and that row counts too.
//
// iOS tells the place of the keyboard only when it changes. A wide window can open while the
// keyboard is there, so the app follows the keyboard from its start.
@Observable
final class PadKeyboard {
    static let shared = PadKeyboard()

    // One more for each change of the keyboard. A window then measures again.
    private(set) var changes = 0
    // The row of keys of the terminal that has the keyboard. iOS puts it at the top of the keyboard.
    // The terminal takes it away again, because iOS does not tell when the small keyboard closes.
    @ObservationIgnored weak var keyRow: UIView? {
        didSet {
            measureAgain()
        }
    }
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
                    self?.changed(to: hides ? nil : frame)
                }
            }
        }
    }

    private func changed(to frame: CGRect?) {
        announced = frame
        measureAgain()
    }

    // The row of keys has its final parent only after the animation. A window that gets a new size
    // also moves the keyboard.
    func measureAgain() {
        changes += 1
        for wait in [0.1, 0.6] {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                self?.changes += 1
            }
        }
    }

    // The points at the bottom of the window that the keyboard covers.
    func height(in window: UIWindow?) -> CGFloat {
        guard let window, let announced else {
            return 0
        }
        let row = frameOfTheKeyRow(in: window)
        let keyboard = window.convert(announced, from: window.screen.coordinateSpace)
        #if DEBUG
        DebugLog.write("pad keyboard: row \(row.map { "\($0)" } ?? "none"), keyboard \(keyboard), window \(window.bounds)")
        #endif
        if let row {
            return height(coveredBy: row, in: window)
        }
        // iOS tells nothing when the iPad turns after the keyboard closed. The frame is then still the one
        // of the old orientation, and in portrait it lies over the bottom of the window. The large
        // keyboard always has the width of the screen.
        guard abs(announced.width - window.screen.bounds.width) < 1 else {
            return 0
        }
        // A text field has no row of keys. After the small keyboard closed, iOS still gives the frame of
        // the row, and nothing is there.
        guard keyboard.height > KeyRow.height + 1, keyboard.maxY >= window.bounds.maxY - 1 else {
            return 0
        }
        return height(coveredBy: keyboard, in: window)
    }

    // The user can move the small keyboard of the iPad to each place. It then covers a part of the
    // window and pushes nothing away.
    private func height(coveredBy frame: CGRect, in window: UIWindow) -> CGFloat {
        guard frame.width >= window.bounds.width - 1 else {
            return 0
        }
        return max(0, window.bounds.maxY - max(frame.minY, 0))
    }

    // The frame that iOS tells has some empty points above the row of keys. With only the row on the
    // screen, that frame can have no height. So the place of the row itself decides. Nil while the
    // row is outside the window, for example during an animation.
    private func frameOfTheKeyRow(in window: UIWindow) -> CGRect? {
        guard let keyRow, let itsWindow = keyRow.window else {
            return nil
        }
        let onTheScreen = itsWindow.convert(keyRow.convert(keyRow.bounds, to: nil), to: window.screen.coordinateSpace)
        let frame = window.convert(onTheScreen, from: window.screen.coordinateSpace)
        return frame.minY > 0 && frame.minY < window.bounds.maxY ? frame : nil
    }
}

// The window that shows a view. The view belongs to the window, so it must not keep the window.
final class PadWindow {
    fileprivate(set) weak var window: UIWindow?
}

struct PadWindowReader: UIViewRepresentable {
    let found: PadWindow
    let onWindow: () -> Void

    func makeUIView(context: Context) -> PadWindowReaderView {
        let view = PadWindowReaderView()
        view.onWindow = { window in
            found.window = window
            onWindow()
        }
        return view
    }

    func updateUIView(_ view: PadWindowReaderView, context: Context) {}
}

final class PadWindowReaderView: UIView {
    var onWindow: (UIWindow?) -> Void = { _ in }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // SwiftUI does not permit a change of its state during this call.
        DispatchQueue.main.async { [weak self] in
            if let self {
                onWindow(window)
            }
        }
    }
}
