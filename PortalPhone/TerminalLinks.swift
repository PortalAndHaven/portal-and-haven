import GhosttyTerminal
import HavenCore
import UIKit

// Finds the link that the user means with a tap or a long press in the terminal of a session.
//
// The engine opens a web link only when the tap is exactly on its row, and a row is about 13 points
// high. A finger often lands one row above or below. The engine also finds no link while the
// program in the session takes the mouse, as Claude Code does in its full screen mode.
final class TerminalLinks {
    // The rows next to the tap, in points. The closest one comes first.
    private static let distances: [CGFloat] = [0, -7, 7, -13, 13]
    // A program that takes the mouse can have a button next to a link.
    private static let distancesWithAMouse: [CGFloat] = [0, -5, 5]

    private weak var view: TerminalView?
    private var isLooking = false
    private var found: String?

    init(in view: TerminalView) {
        self.view = view
    }

    // The engine reports the link below its mouse pointer, inside the call that moves the pointer.
    func pointerIsOver(_ link: String?) {
        if isLooking, let link {
            found = link
        }
    }

    // A link that opens with no question: a web link or a mail link.
    func webLink(near point: CGPoint) -> String? {
        links(near: point).first { link in
            if case .open = TerminalLink(link, permittedSchemes: []) {
                return true
            }
            return false
        }
    }

    func link(near point: CGPoint) -> String? {
        links(near: point).first { _ in true }
    }

    private func links(near point: CGPoint) -> some Sequence<String> {
        let distances = view?.isMouseCaptured == true ? Self.distancesWithAMouse : Self.distances
        return distances.lazy.compactMap { [self] in link(at: CGPoint(x: point.x, y: point.y + $0)) }
    }

    // The engine shows a link only with Command. With Shift, the pointer is for the terminal and
    // not for the program that takes the mouse. The engine looks again only after a move to a
    // different cell, so the pointer comes from outside the terminal and goes back there.
    private func link(at point: CGPoint) -> String? {
        guard let view, view.bounds.contains(point) else {
            return nil
        }
        let forTheTerminal: TerminalInputModifiers = view.isMouseCaptured ? .shift : []
        found = nil
        isLooking = true
        defer {
            isLooking = false
        }
        view.sendMousePos(x: -1, y: -1, modifiers: forTheTerminal)
        view.sendMousePos(x: point.x, y: point.y, modifiers: forTheTerminal.union(.super_))
        view.sendMousePos(x: -1, y: -1, modifiers: forTheTerminal)
        return found
    }
}

// A tap on a web link. Each other tap goes to the engine: it ends a selection, clicks in the
// program or opens and closes the keyboard.
final class LinkTap: UITapGestureRecognizer, UIGestureRecognizerDelegate {
    private(set) var link: String?
    private var findLink: (CGPoint) -> String? = { _ in nil }
    private var stopsAScroll = false

    convenience init(target: Any, action: Selector, findLink: @escaping (CGPoint) -> String?) {
        self.init(target: target, action: action)
        self.findLink = findLink
        allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        delegate = self
    }

    // A single tap of the engine waits for this one. This one waits for a double tap, which
    // selects a word.
    func goBeforeTheTaps(of view: UIView) {
        for case let tap as UITapGestureRecognizer in view.gestureRecognizers ?? [] {
            if tap.numberOfTapsRequired == 1 {
                tap.require(toFail: self)
            } else {
                require(toFail: tap)
            }
        }
        view.addGestureRecognizer(self)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        stopsAScroll = view?.subviews.contains { ($0 as? UIScrollView)?.isDecelerating == true } == true
        return true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        link = stopsAScroll ? nil : findLink(location(in: view))
        return link != nil
    }
}
