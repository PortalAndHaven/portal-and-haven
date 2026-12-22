import GhosttyTerminal
import HavenCore
import UIKit

// Finds the link that the user means with a tap or a long press in the terminal of a session.
//
// The engine opens a web link only when the tap is exactly on its row, and a row is about 13 points
// high. A finger often lands one row above or below. The engine also finds no link while the
// program in the session takes the mouse, as Claude Code does in its full screen mode.
final class TerminalLinks {
    enum Target {
        case link(String)
        // A path in the text, or a link to a file on the Mac with Haven.
        case file(FileLink)
    }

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

    // What the menu of a long press is about. `selectedText` is the word below the finger, or what
    // the user selected with the handles.
    //
    // A long press shows with its selection which word it took. So a path counts only when it is
    // exactly there. Claude Code shows many paths close to each other.
    func target(near point: CGPoint, selectedText: String?) -> Target? {
        if let selectedText, selectedText.contains(" "), let file = PathInTerminal.selected(selectedText) {
            return .file(file)
        }
        // A link with a scheme says itself what it is. The engine also gives a path as a link, but
        // only up to a space or to the end of its row. So the text decides about a path.
        if let exact = link(at: point), Self.isALink(exact) {
            return FileLink(link: exact).map(Target.file) ?? .link(exact)
        }
        if let file = view?.path(at: point) ?? selectedText.flatMap(PathInTerminal.selected) {
            return .file(file)
        }
        // A press beside a link or a path, such as on the empty row above it, selects no word. Then the
        // closest file counts too.
        let isOnNoWord = selectedText?.contains { !$0.isWhitespace } != true
        for place in places(near: point) {
            if let link = link(at: place), Self.isALink(link) {
                guard let file = FileLink(link: link) else {
                    return .link(link)
                }
                if isOnNoWord {
                    return .file(file)
                }
            }
            if isOnNoWord, let file = view?.path(at: place) {
                return .file(file)
            }
        }
        return nil
    }

    private static func isALink(_ text: String) -> Bool {
        text.contains("://") || TerminalLink(text, permittedSchemes: []) != nil
    }

    private func links(near point: CGPoint) -> some Sequence<String> {
        places(near: point).lazy.compactMap { [self] in link(at: $0) }
    }

    private func places(near point: CGPoint) -> [CGPoint] {
        let distances = view?.isMouseCaptured == true ? Self.distancesWithAMouse : Self.distances
        return distances.map { CGPoint(x: point.x, y: point.y + $0) }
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

extension TerminalView {
    // A path can start on the row above and end on the row below. A long line of the terminal can
    // have some rows more.
    private static let rowsAround = 4

    // The path in the text at a point of this view. See `PathInTerminal` for what the engine misses.
    fileprivate func path(at point: CGPoint) -> FileLink? {
        // The engine gives the nearest cell for a point outside its grid.
        guard bounds.contains(point), let surface, let cell = viewportCell(at: point), let last = viewportCell(at: CGPoint(x: bounds.maxX, y: bounds.maxY)) else {
            return nil
        }
        let columns = last.column + 1
        func text(_ cells: ClosedRange<Int>) -> String {
            surface.readCells(cells, columns: columns, viewport: true)?.text ?? ""
        }
        let numbers = Array(max(0, cell.row - Self.rowsAround)...max(cell.row, min(last.row, cell.row + Self.rowsAround)))
        let texts = numbers.map { text($0 * columns...($0 + 1) * columns - 1) }
        let rows = numbers.indices.map { index in
            guard index < numbers.count - 1, !texts[index + 1].isEmpty else {
                return TerminalRow(text: texts[index])
            }
            // The engine joins a row with the next one when the terminal itself broke the line.
            let both = text(numbers[index] * columns...(numbers[index] + 2) * columns - 1)
            return TerminalRow(text: texts[index], continues: !both.contains("\n"))
        }
        return PathInTerminal.find(in: rows, row: cell.row - numbers[0], column: cell.column, columns: columns)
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
