import Foundation
import Testing
@testable import HavenClient
@testable import HavenWire

// A model of the engine of a terminal view. A cell has whole pixels, as in the real engine. So
// a small change of the text size can leave the grid as it is.
@MainActor
private final class ModelView {
    // The width of the place of the view in the window, in pixels.
    var placeWidth: Int
    let height = 2400
    private(set) var textSize: Float
    private(set) var extraWidth = 0
    private(set) var textSizesSet: [Float] = []
    private(set) var extraWidthsSet: [Int] = []
    // False for an engine that reports its new grid after the call, as a slow engine does.
    var reportsInsideTheCall = true
    // False for a new engine that reported its first grid and no text size yet.
    var engineKnowsItsTextSize = true
    private var reportedGrid: TerminalSize?

    let fitter = TerminalFitter()
    private(set) var ownSizes: [TerminalSize] = []
    private(set) var textSizesOfTheUser: [Float] = []
    private(set) var settled: [(columns: UInt16, rows: UInt16, report: Int)] = []
    private(set) var waits: [Int] = []

    init(placeWidth: Int = 1200, textSize: Float = 9) {
        self.placeWidth = placeWidth
        self.textSize = textSize
        fitter.view = TerminalFitter.View(
            textSize: { [unowned self] in engineKnowsItsTextSize ? self.textSize : nil },
            setTextSize: { [unowned self] size in
                textSizesSet.append(size)
                self.textSize = size
                if reportsInsideTheCall {
                    reportTheGrid()
                }
                // The engine reports each text size, also one that the fitter set.
                fitter.textSizeReported(size)
            },
            setExtraWidth: { [unowned self] pixels in
                extraWidthsSet.append(pixels)
                extraWidth = pixels
                if reportsInsideTheCall {
                    reportTheGrid()
                }
            }
        )
        fitter.onOwnSize = { [unowned self] in ownSizes.append($0) }
        fitter.onTextSizeOfTheUser = { [unowned self] in textSizesOfTheUser.append($0) }
        fitter.onSettled = { [unowned self] columns, rows, report in settled.append((columns, rows, report)) }
        fitter.onWait = { [unowned self] in waits.append($0) }
        fitter.onReport = { [unowned self] in reportWaits = true }
    }

    // Two pixels for each point of the text, with a smallest cell of one pixel.
    var cellWidth: Int {
        max(1, Int((textSize * 16 / 9).rounded()))
    }

    var grid: TerminalSize {
        let cellHeight = cellWidth * 2
        return TerminalSize(
            columns: UInt16((placeWidth + extraWidth) / cellWidth),
            rows: UInt16(height / cellHeight),
            cellWidth: UInt16(cellWidth),
            cellHeight: UInt16(cellHeight)
        )
    }

    // The engine reports a grid only when the grid changed.
    func reportTheGrid() {
        guard grid != reportedGrid else {
            return
        }
        reportedGrid = grid
        fitter.engineReported(grid, widthInPixels: UInt32(placeWidth + extraWidth))
    }

    // The real view calls the fitter again a moment after each wait. A step that leaves the
    // grid as it is gives no report, and the fitter then waits.
    // An engine that reports later gives its report in that moment.
    func doTheWaits() {
        while waitsDone < waits.count, waitsDone < 100 {
            let number = waits[waitsDone]
            waitsDone += 1
            reportTheGrid()
            theEngineReturns()
            fitter.continueAfterTheWait(number)
        }
    }

    private var waitsDone = 0
    private var reportWaits = false

    // The real view calls the fitter again when the engine has returned from the call in which
    // it reported a grid.
    func theEngineReturns() {
        guard reportWaits else {
            return
        }
        reportWaits = false
        fitter.continueAfterTheReport()
    }

    // The user chose a text size. The engine reports the new grid first and the text size after it.
    func theUserChooses(textSize: Float) {
        self.textSize = textSize
        reportTheGrid()
        fitter.textSizeReported(textSize)
        theEngineReturns()
        doTheWaits()
    }

    func start() {
        fitter.textSizeReported(textSize)
        reportTheGrid()
        theEngineReturns()
        doTheWaits()
    }

    func theWindowGetsTheWidth(_ pixels: Int) {
        placeWidth = pixels
        reportTheGrid()
        theEngineReturns()
        doTheWaits()
    }

    func theSessionHas(columns: UInt16, ofThisWindow: Bool = false, report: Int = 1) {
        let note = SessionSizeNote(size: TerminalSize(columns: columns, rows: 48), isOfThisWindow: ofThisWindow)
        fitter.sessionSizeReported(note, report: report)
        doTheWaits()
    }
}

@MainActor
struct TerminalFitTests {
    @Test func aWiderSessionShowsWithExactlyItsColumnsInSmallerText() {
        let view = ModelView()
        view.start()
        let ownColumns = view.grid.columns

        view.theSessionHas(columns: 137)

        #expect(ownColumns == 75)
        #expect(view.grid.columns == 137)
        #expect(view.textSize < 9)
        #expect(view.textSize >= TerminalFit.lowestTextSize)
        #expect(view.extraWidth <= 0)
        #expect(view.fitter.showsSmallerText)
        #expect(view.settled.map(\.columns) == [137])
        #expect(view.settled.map(\.report) == [1])
    }

    @Test func theSmallerTextIsNoTextSizeOfTheUserAndNoOwnSize() {
        let view = ModelView()
        view.start()
        let own = view.grid

        view.theSessionHas(columns: 137)

        #expect(view.textSizesOfTheUser == [9])
        #expect(view.ownSizes == [own])
    }

    @Test func theWindowThatGetsTheSessionHasItsOwnWidthAndItsNormalTextAgain() {
        let view = ModelView()
        view.start()
        let own = view.grid
        view.theSessionHas(columns: 137)

        view.theSessionHas(columns: own.columns, ofThisWindow: true, report: 2)

        #expect(view.textSize == 9)
        #expect(view.extraWidth == 0)
        #expect(view.grid == own)
        #expect(!view.fitter.showsSmallerText)
        #expect(view.settled.last?.columns == own.columns)
        #expect(view.settled.last?.report == 2)
        #expect(view.textSizesOfTheUser == [9])
    }

    @Test func aSessionThatIsNotWiderLeavesTheViewAsItIs() {
        let view = ModelView()
        view.start()

        view.theSessionHas(columns: 60)

        #expect(view.textSizesSet.isEmpty)
        #expect(view.extraWidthsSet.isEmpty)
        #expect(!view.fitter.showsSmallerText)
        #expect(view.settled.map(\.columns) == [75])
    }

    @Test func aSessionOfThisWindowLeavesTheViewAsItIs() {
        let view = ModelView()
        view.start()

        view.theSessionHas(columns: 200, ofThisWindow: true)

        #expect(view.textSizesSet.isEmpty)
        #expect(view.extraWidthsSet.isEmpty)
        #expect(view.settled.map(\.columns) == [75])
    }

    // Haven gets a window only after the window gave its own size.
    @Test func anEngineWithNoTextSizeYetStillGivesTheSizeOfTheWindow() {
        let view = ModelView()
        view.engineKnowsItsTextSize = false

        view.reportTheGrid()
        view.theEngineReturns()

        #expect(view.ownSizes == [view.grid])
        #expect(view.textSizesSet.isEmpty)
    }

    @Test func withNoSizeFromHavenTheViewOnlyReportsItsOwnSize() {
        let view = ModelView()

        view.start()
        view.theWindowGetsTheWidth(900)

        #expect(view.ownSizes.map(\.columns) == [75, 56])
        #expect(view.textSizesSet.isEmpty)
        #expect(view.extraWidthsSet.isEmpty)
        #expect(view.settled.isEmpty)
    }

    @Test func aSessionThatIsTooWideKeepsTheLowestTextSizeAndIsCutAtTheRight() {
        let view = ModelView()
        view.start()

        view.theSessionHas(columns: 400)

        #expect(view.textSize == TerminalFit.lowestTextSize)
        #expect(view.grid.columns == 400)
        #expect(view.extraWidth > 0)
        #expect(view.settled.map(\.columns) == [400])
    }

    @Test func aTextSizeThatTheUserChoosesStays() {
        let view = ModelView()
        view.start()

        view.theUserChooses(textSize: 12)

        #expect(view.textSizesSet.isEmpty)
        #expect(view.textSize == 12)
        #expect(view.textSizesOfTheUser == [9, 12])
        #expect(view.ownSizes.last == view.grid)
    }

    @Test func theNormalTextSizeIsTheLastChoiceOfTheUser() {
        let view = ModelView()
        view.start()
        view.theUserChooses(textSize: 12)
        view.theSessionHas(columns: 137)

        view.theSessionHas(columns: view.ownSizes.last?.columns ?? 0, ofThisWindow: true, report: 2)

        #expect(view.textSize == 12)
        #expect(view.textSizesOfTheUser == [9, 12])
    }

    @Test func aNewWidthOfTheSessionGivesANewTextSize() {
        let view = ModelView()
        view.start()
        view.theSessionHas(columns: 137)
        let textSizeFor137 = view.textSize

        view.theSessionHas(columns: 100, report: 2)

        #expect(view.grid.columns == 100)
        #expect(view.textSize > textSizeFor137)
        #expect(view.textSize < 9)
        #expect(view.settled.map(\.columns) == [137, 100])
    }

    @Test func theSameWiderSessionAgainChangesNothing() {
        let view = ModelView()
        view.start()
        view.theSessionHas(columns: 137)
        let changes = view.textSizesSet.count + view.extraWidthsSet.count

        view.theSessionHas(columns: 137, report: 2)

        #expect(view.textSizesSet.count + view.extraWidthsSet.count == changes)
        #expect(view.settled.map(\.report) == [1, 2])
    }

    @Test func aNewWidthOfTheWindowGivesANewTextSize() {
        let view = ModelView()
        view.start()
        view.theSessionHas(columns: 137)
        let textSizeOfTheNarrowWindow = view.textSize

        view.theWindowGetsTheWidth(1800)

        #expect(view.grid.columns == 137)
        #expect(view.textSize > textSizeOfTheNarrowWindow)
        #expect(view.ownSizes.last?.columns == 112)
    }

    @Test func anEngineThatReportsLaterGetsThereAfterEachWait() {
        let view = ModelView()
        view.start()
        view.reportsInsideTheCall = false

        view.theSessionHas(columns: 137)

        #expect(!view.waits.isEmpty)
        #expect(view.grid.columns == 137)
        #expect(view.settled.map(\.columns) == [137])
    }

    // The view calls the fitter again a moment after each wait. A report of the engine can
    // come in that moment and start the next change. The call for the wait before it is then
    // too late: the grid of that next change is not there yet.
    @Test func aCallForAWaitOfAnEarlierChangeDoesNothing() {
        let view = ModelView()
        view.start()
        view.reportsInsideTheCall = false
        let note = SessionSizeNote(size: TerminalSize(columns: 137, rows: 48), isOfThisWindow: false)
        view.fitter.sessionSizeReported(note, report: 1)
        let firstWait = view.waits.last ?? 0
        view.reportTheGrid()
        view.theEngineReturns()
        let changesAfterTheReport = view.textSizesSet.count + view.extraWidthsSet.count

        view.fitter.continueAfterTheWait(firstWait)

        #expect(changesAfterTheReport == 2)
        #expect(view.textSizesSet.count + view.extraWidthsSet.count == changesAfterTheReport)
    }

    // The engine reports a new grid in the middle of its own work, for example inside a change
    // of the text size that the user made with a key. A change of the view by the fitter at
    // that moment would start a second change of the engine inside the first one.
    @Test func theFitterChangesNothingInsideAReportOfTheEngine() {
        let view = ModelView()
        view.start()
        view.theSessionHas(columns: 137)
        let changes = view.textSizesSet.count + view.extraWidthsSet.count

        view.placeWidth = 1800
        view.reportTheGrid()
        let changesInsideTheReport = view.textSizesSet.count + view.extraWidthsSet.count
        view.theEngineReturns()
        view.doTheWaits()

        #expect(changesInsideTheReport == changes)
        #expect(view.textSizesSet.count + view.extraWidthsSet.count > changes)
        #expect(view.grid.columns == 137)
    }

    // The engine reports the new grid first and the text size after it. The fitter must hear
    // the text size of the user before it makes the text smaller for the session.
    @Test func aTextSizeOfTheUserThatMakesTheWindowTooNarrowIsStillATextSizeOfTheUser() {
        let view = ModelView()
        view.start()
        view.theSessionHas(columns: 70)

        view.theUserChooses(textSize: 12)

        #expect(view.textSizesOfTheUser == [9, 12])
        #expect(view.ownSizes.last?.columns == 57)
        #expect(view.grid.columns == 70)
        #expect(view.fitter.showsSmallerText)
    }

    // A size from Haven can come between a report of the engine and the call of the view for
    // that report. The fitter then works with the grid of the report at once. The call that
    // comes after it must not start a step from a grid that the engine has not changed yet.
    @Test func aCallForAReportThatTheFitterUsedAlreadyDoesNothing() {
        let view = ModelView()
        view.start()
        view.reportsInsideTheCall = false
        let note = SessionSizeNote(size: TerminalSize(columns: 137, rows: 48), isOfThisWindow: false)
        view.fitter.sessionSizeReported(note, report: 1)
        view.reportTheGrid()
        view.fitter.sessionSizeReported(note, report: 2)
        let changesAfterTheSize = view.textSizesSet.count + view.extraWidthsSet.count

        view.theEngineReturns()

        #expect(changesAfterTheSize == 2)
        #expect(view.textSizesSet.count + view.extraWidthsSet.count == changesAfterTheSize)
    }

    @Test func theFirstSmallerTextSizeFollowsTheColumns() {
        let engine = TerminalFit.Engine(textSize: 9, columns: 72, cellWidth: 16, extraWidth: 0)

        let step = TerminalFit.fitStep(sessionColumns: 144, engine: engine, textSizesTried: 0)

        #expect(step == .textSize(4.5))
    }

    @Test func noTextSizeIsBelowTheLowest() {
        let engine = TerminalFit.Engine(textSize: 9, columns: 72, cellWidth: 16, extraWidth: 0)
        let atTheLowest = TerminalFit.Engine(textSize: TerminalFit.lowestTextSize, columns: 150, cellWidth: 7, extraWidth: 0)

        let first = TerminalFit.fitStep(sessionColumns: 400, engine: engine, textSizesTried: 0)
        let next = TerminalFit.fitStep(sessionColumns: 400, engine: atTheLowest, textSizesTried: 1)

        #expect(first == .textSize(TerminalFit.lowestTextSize))
        #expect(next == .extraWidth(250 * 7))
    }

    @Test func theWidthOfTheViewLeavesOutTheColumnsThatAreTooMany() {
        let engine = TerminalFit.Engine(textSize: 4.5, columns: 150, cellWidth: 8, extraWidth: 0)

        let step = TerminalFit.fitStep(sessionColumns: 137, engine: engine, textSizesTried: 1)

        #expect(step == .extraWidth(-13 * 8))
    }

    @Test func theWayBackTakesTheWidthFirstAndTheTextSizeAfterIt() {
        let narrow = TerminalFit.Engine(textSize: 4.5, columns: 137, cellWidth: 8, extraWidth: -104)
        let ownWidth = TerminalFit.Engine(textSize: 4.5, columns: 150, cellWidth: 8, extraWidth: 0)
        let normal = TerminalFit.Engine(textSize: 9, columns: 75, cellWidth: 16, extraWidth: 0)

        #expect(TerminalFit.normalStep(normalTextSize: 9, engine: narrow) == .extraWidth(0))
        #expect(TerminalFit.normalStep(normalTextSize: 9, engine: ownWidth) == .textSize(9))
        #expect(TerminalFit.normalStep(normalTextSize: 9, engine: normal) == .settled)
    }
}
