import Foundation
import HavenWire

// A session has one size, the size of the window that the user uses. A window with fewer columns
// cannot draw that screen at its normal text size: each long line would break. So such a window
// shows the screen in smaller text, with exactly the columns of the session.
//
// The engine of a terminal draws a cell with whole pixels. So no text size gives an exact number
// of columns. The text size makes the columns of the session fit, and the width of the view
// then leaves out the columns that are too many.
public enum TerminalFit {
    // The lowest text size of the engine for a session that is wider. It is the lowest size
    // that a pinch on the iPhone gives. Below it nobody can read a letter. A session that is
    // wider still keeps this size, and its right part is outside the window.
    public static let lowestTextSize: Float = 4

    // A small change of the text size can leave the pixels of a cell as they are. So each new
    // size is at least this part smaller.
    static let largestPartOfTheSizeBefore: Float = 0.98
    static let mostTextSizes = 8

    // What the engine of the view shows now.
    public struct Engine: Equatable, Sendable {
        public var textSize: Float
        public var columns: UInt16
        // In pixels.
        public var cellWidth: UInt32
        // The pixels that the view is wider than its place in the window. Below zero for a
        // view that is narrower.
        public var extraWidth: Int

        public init(textSize: Float, columns: UInt16, cellWidth: UInt32, extraWidth: Int) {
            self.textSize = textSize
            self.columns = columns
            self.cellWidth = cellWidth
            self.extraWidth = extraWidth
        }
    }

    public enum Step: Equatable, Sendable {
        case textSize(Float)
        case extraWidth(Int)
        // The view shows what it must show.
        case settled
    }

    // The way back to the view as the user set it: its own width and its normal text size.
    public static func normalStep(normalTextSize: Float, engine: Engine) -> Step {
        if engine.extraWidth != 0 {
            return .extraWidth(0)
        }
        if abs(engine.textSize - normalTextSize) >= 0.01 {
            return .textSize(normalTextSize)
        }
        return .settled
    }

    // The way to a view with exactly the columns of a session that is wider than the view.
    // `textSizesTried` counts the text sizes of this way so far.
    public static func fitStep(sessionColumns: UInt16, engine: Engine, textSizesTried: Int) -> Step {
        let columns = Int(engine.columns)
        let wanted = Int(sessionColumns)
        let cell = Int(engine.cellWidth)
        guard cell > 0, columns > 0, columns != wanted else {
            return .settled
        }
        if columns > wanted {
            return .extraWidth(engine.extraWidth - (columns - wanted) * cell)
        }
        if engine.extraWidth < 0 {
            return .extraWidth(min(0, engine.extraWidth + (wanted - columns) * cell))
        }
        if engine.extraWidth == 0, engine.textSize > lowestTextSize, textSizesTried < mostTextSizes {
            let exact = engine.textSize * Float(columns) / Float(wanted)
            return .textSize(max(lowestTextSize, min(exact, engine.textSize * largestPartOfTheSizeBefore)))
        }
        // The text is as small as it gets. The view becomes wider than its place, and the
        // window cuts it at the right.
        return .extraWidth(engine.extraWidth + (wanted - columns) * cell)
    }
}

// Makes a terminal view show a session of a different size. The view gives it each report of
// its engine and does what this class asks. This class has no clock and uses no engine itself,
// so a test can run it with a model of an engine.
@MainActor
public final class TerminalFitter {
    // What the fitter does with the view. After each change, the view must make its engine
    // read the new size at once, so the report of the new grid comes inside the call.
    public struct View {
        // The text size of the engine now. Nil while the view has no engine.
        public var textSize: () -> Float?
        public var setTextSize: (Float) -> Void
        // In pixels. See `TerminalFit.Engine.extraWidth`.
        public var setExtraWidth: (Int) -> Void

        public init(textSize: @escaping () -> Float?, setTextSize: @escaping (Float) -> Void, setExtraWidth: @escaping (Int) -> Void) {
            self.textSize = textSize
            self.setTextSize = setTextSize
            self.setExtraWidth = setExtraWidth
        }
    }

    public var view: View?
    // The size of this window at its normal text size. Haven gives the session this size when
    // the user uses this window.
    public var onOwnSize: (TerminalSize) -> Void = { _ in }
    // A text size that the user chose. The smaller text for a wider session never comes here.
    public var onTextSizeOfTheUser: (Float) -> Void = { _ in }
    // The view shows the size of a report of Haven, with this grid. The number is the number
    // of that report.
    public var onSettled: (_ columns: UInt16, _ rows: UInt16, _ report: Int) -> Void = { _, _, _ in }
    public var onChange: (_ showsSmallerText: Bool) -> Void = { _ in }
    // The engine gave no report inside a call. It reports a grid only when the grid changed.
    // The view calls `continueAfterTheWait` with this number a moment later. A report that
    // comes in that moment goes on at once, and the call with the number then does nothing.
    public var onWait: (Int) -> Void = { _ in }
    // The engine reported a grid, and not inside a change of the fitter. The engine can be in
    // the middle of its own work then, such as a text size that the user chose with a key. A
    // change of the view at that moment would start a second change inside the first one. So
    // the view calls `continueAfterTheReport` when the engine has returned.
    public var onReport: () -> Void = {}

    public private(set) var showsSmallerText = false {
        didSet {
            if showsSmallerText != oldValue {
                onChange(showsSmallerText)
            }
        }
    }

    private enum Phase: Equatable {
        // Nothing to do until the next report.
        case resting
        // On the way to the normal text size. Only there the fitter can read the own size of
        // the window.
        case measuring
        case fitting(columns: UInt16)
    }

    private struct Grid: Equatable {
        var size: TerminalSize
        var widthInPixels: UInt32
    }

    private static let mostSteps = 24

    private var phase = Phase.resting
    private var grid: Grid?
    private var extraWidth = 0
    private var normalTextSize: Float?
    private var note: SessionSizeNote?
    private var reportToAnswer: Int?
    private var reportedOwnSize: TerminalSize?
    private var fittedColumns: UInt16?
    // The width of the place of the view when the smaller text settled, in pixels.
    private var widthOfThePlace: UInt32?
    private var isSettling = false
    private var gridArrived = false
    // True from a report of the engine until the fitter works with the grid of that report.
    private var reportWaits = false
    private var steps = 0
    private var textSizesTried = 0
    // One more for each change that the fitter made to the view.
    private var changes = 0
    // True from the first change that the fitter made to the view until the view is back as the
    // user set it. While false, each text size of the engine is a choice of the user.
    private var changedTheView = false

    public init() {}

    // Each grid that the engine reports. The fitter changes nothing in the view inside this call.
    public func engineReported(_ size: TerminalSize, widthInPixels: UInt32) {
        grid = Grid(size: size, widthInPixels: widthInPixels)
        gridArrived = true
        guard !isSettling, !reportWaits else {
            return
        }
        reportWaits = true
        onReport()
    }

    // The engine returned from the call in which it reported a grid. This does nothing when the
    // fitter used that grid already, for example for a size that Haven sent in the meantime.
    public func continueAfterTheReport() {
        guard reportWaits, !isSettling else {
            return
        }
        settle()
    }

    // Each text size that the engine reports.
    public func textSizeReported(_ size: Float) {
        guard !changedTheView else {
            return
        }
        normalTextSize = size
        onTextSizeOfTheUser(size)
    }

    // Haven sent the size of the session.
    public func sessionSizeReported(_ note: SessionSizeNote, report: Int) {
        self.note = note
        reportToAnswer = report
        // The same wider session as before needs no new measure.
        if !(showsSmallerText && wantedColumns == fittedColumns) {
            start(.measuring)
        }
        settle()
    }

    // No report came after the change with this number. So the grid of the engine is the grid
    // of before that change.
    public func continueAfterTheWait(_ number: Int) {
        guard number == changes, !gridArrived, !isSettling else {
            return
        }
        settle()
    }

    // The columns of a session that this window shows and does not have itself.
    private var wantedColumns: UInt16? {
        guard let note, !note.isOfThisWindow else {
            return nil
        }
        return note.size.columns
    }

    private func start(_ phase: Phase) {
        self.phase = phase
        steps = 0
        textSizesTried = 0
    }

    private func settle() {
        reportWaits = false
        guard let view, grid != nil else {
            return
        }
        isSettling = true
        defer { isSettling = false }

        while let grid {
            // An engine with no text size yet cannot show smaller text. The window must still
            // give its own size, or Haven never gets a size for it.
            guard let textSize = view.textSize() else {
                if !changedTheView, grid.size != reportedOwnSize {
                    reportedOwnSize = grid.size
                    onOwnSize(grid.size)
                }
                phase = .resting
                answer(grid)
                return
            }
            let engine = TerminalFit.Engine(textSize: textSize, columns: grid.size.columns, cellWidth: UInt32(grid.size.cellWidth), extraWidth: extraWidth)
            let step: TerminalFit.Step

            switch phase {
            case .resting:
                if !showsSmallerText {
                    start(.measuring)
                    continue
                }
                // The window changed its width, for example after a turn of the iPhone.
                let place = UInt32(clamping: Int(grid.widthInPixels) - extraWidth)
                if place != widthOfThePlace {
                    start(.measuring)
                    continue
                }
                if let fittedColumns, grid.size.columns != fittedColumns {
                    start(.fitting(columns: fittedColumns))
                    continue
                }
                answer(grid)
                return
            case .measuring:
                // A view that the fitter did not change has the text size of the user. The
                // engine reports a new grid before it reports the text size of that grid.
                let normal = changedTheView ? normalTextSize ?? textSize : textSize
                normalTextSize = normal
                step = TerminalFit.normalStep(normalTextSize: normal, engine: engine)
                if step == .settled {
                    changedTheView = false
                    showsSmallerText = false
                    fittedColumns = nil
                    widthOfThePlace = nil
                    if grid.size != reportedOwnSize {
                        reportedOwnSize = grid.size
                        onOwnSize(grid.size)
                    }
                    if let wantedColumns, wantedColumns > grid.size.columns {
                        start(.fitting(columns: wantedColumns))
                        continue
                    }
                    phase = .resting
                    answer(grid)
                    return
                }
            case .fitting(let columns):
                step = TerminalFit.fitStep(sessionColumns: columns, engine: engine, textSizesTried: textSizesTried)
                if step == .settled {
                    rest(withSmallerTextFor: columns, grid)
                    return
                }
            }

            guard steps < Self.mostSteps else {
                // The engine did not get there. The screen must still show.
                if case .fitting(let columns) = phase {
                    rest(withSmallerTextFor: columns, grid)
                } else {
                    // The view is as close to the choice of the user as the engine gets. A
                    // later text size of the engine must count as a choice of the user again.
                    changedTheView = false
                    showsSmallerText = false
                    phase = .resting
                    answer(grid)
                }
                return
            }
            steps += 1
            changes += 1
            gridArrived = false
            changedTheView = true
            switch step {
            case .textSize(let size):
                if phase != .measuring {
                    textSizesTried += 1
                }
                view.setTextSize(size)
            case .extraWidth(let pixels):
                extraWidth = pixels
                view.setExtraWidth(pixels)
            case .settled:
                break
            }
            if !gridArrived {
                onWait(changes)
                return
            }
        }
    }

    private func rest(withSmallerTextFor columns: UInt16, _ grid: Grid) {
        fittedColumns = columns
        widthOfThePlace = UInt32(clamping: Int(grid.widthInPixels) - extraWidth)
        phase = .resting
        showsSmallerText = true
        answer(grid)
    }

    private func answer(_ grid: Grid) {
        guard let report = reportToAnswer else {
            return
        }
        reportToAnswer = nil
        onSettled(grid.size.columns, grid.size.rows, report)
    }
}
