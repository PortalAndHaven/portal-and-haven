import HavenClient
import SwiftUI
import UIKit

// A text file with everything that the view needs of it.
nonisolated struct ShownText: Sendable {
    // The colors of a larger file take too long.
    private static let mostUnitsWithColors = 1_000_000

    let original: String
    // With the marks of `FileText.forTheScreen`. Each place below is a place in this text.
    let text: String
    let tokens: [CodeToken]
    let lineStarts: [Int]
    // The number of columns of the widest line. A letter of Chinese or Japanese takes two.
    let widestLine: Int
    // The place that must be at the top.
    let start: Int
    // The characters of the line of the path. Nil for a path without a line.
    let marked: Range<Int>?

    init(_ original: String, fileName: String, line: Int?) {
        let shown = FileText.forTheScreen(original)
        let language = shown.utf16.count <= Self.mostUnitsWithColors ? CodeLanguage(fileName: fileName) : nil
        self.original = original
        text = shown
        tokens = language.map { CodeTokens.find(in: shown, language: $0) } ?? []
        lineStarts = FileText.lineStarts(in: shown)
        widestLine = Self.widestLine(in: shown)
        start = FileText.start(ofLine: line ?? 1, in: shown)
        marked = line.flatMap { FileText.characters(ofLine: $0, in: shown) }
    }

    private static func widestLine(in text: String) -> Int {
        var widest = 0
        var columns = 0
        for unit in text.utf16 {
            switch unit {
            case 0x0A, 0x0D, 0x2029: columns = 0
            case 0x09: columns += FileFont.columnsOfATab
            default: columns += unit >= 0x1100 ? 2 : 1
            }
            widest = max(widest, columns)
        }
        return widest
    }

    // The number of the line that starts at this place. Nil for the second part of a very long line.
    func line(startingAt place: Int) -> Int? {
        var range = 0..<lineStarts.count
        while !range.isEmpty {
            let middle = range.lowerBound + range.count / 2
            if lineStarts[middle] == place {
                return middle + 1
            }
            range = lineStarts[middle] < place ? (middle + 1)..<range.upperBound : range.lowerBound..<middle
        }
        return nil
    }
}

// The menu of the viewer asks for the search. The view opens it when it is on the screen.
@Observable
final class FileFind {
    fileprivate var isWanted = false

    func open() {
        isWanted = true
    }
}

nonisolated enum FileFont {
    static let columnsOfATab = 4
    // The font of iOS is wider than the font of the drawing. With this factor, a row has the same
    // number of characters as in the drawing.
    private static let factor = 11.6 / 12
    private static let lineHeightFactor: CGFloat = 1.6

    static func font(ofSize size: Int) -> UIFont {
        .monospacedSystemFont(ofSize: CGFloat(size) * factor, weight: .regular)
    }

    // UIKit gives the font a whole number of points.
    static func roomBetweenTheRows(ofSize size: Int) -> CGFloat {
        max(0, CGFloat(size) * lineHeightFactor - font(ofSize: size).lineHeight.rounded(.up))
    }

    static func columnWidth(ofSize size: Int) -> CGFloat {
        ("0" as NSString).size(withAttributes: [.font: font(ofSize: size)]).width
    }
}

extension CodeToken.Kind {
    var color: Color {
        switch self {
        case .keyword: Palette.accent
        case .type: Palette.blueText
        case .string: Palette.greenText
        case .number: Palette.warningText
        case .comment: Palette.secondaryLabel
        case .removal: Palette.redText
        }
    }
}

struct FileTextView: UIViewRepresentable {
    let text: ShownText
    let textSize: Int
    let wrapsLines: Bool
    let find: FileFind

    func makeUIView(context: Context) -> FileTextArea {
        FileTextArea(text: text, textSize: textSize, wrapsLines: wrapsLines)
    }

    func updateUIView(_ view: FileTextArea, context: Context) {
        view.show(textSize: textSize, wrapsLines: wrapsLines)
        if find.isWanted {
            // SwiftUI does not permit a change of the state during this call.
            DispatchQueue.main.async {
                find.isWanted = false
                view.openTheSearch()
            }
        }
    }
}

// The text, with the numbers of its lines at the left. A file with long lines moves to the side
// below the numbers.
final class FileTextArea: UIView, UIScrollViewDelegate, UITextViewDelegate {
    private let text: ShownText
    private var textSize: Int
    private var wrapsLines: Bool
    private let sideways = UIScrollView()
    private let textView: LinesView
    private let numbers = LineNumbers()
    private let mark = LineMark()
    private var laidOutWidth: CGFloat = 0

    init(text: ShownText, textSize: Int, wrapsLines: Bool) {
        self.text = text
        self.textSize = textSize
        self.wrapsLines = wrapsLines
        textView = LinesView(text: text)
        super.init(frame: .zero)
        backgroundColor = UIColor(Palette.windowBackground)
        sideways.contentInsetAdjustmentBehavior = .never
        sideways.showsVerticalScrollIndicator = false
        sideways.delegate = self
        sideways.addSubview(textView)
        if text.marked != nil {
            mark.textView = textView
            addSubview(mark)
        }
        addSubview(sideways)
        numbers.text = text
        numbers.textView = textView
        addSubview(numbers)
        textView.delegate = self
        setTheText()
        // The view must not show the start of the file before it goes to the line.
        textView.alpha = text.start > 0 ? 0 : 1
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(textSize: Int, wrapsLines: Bool) {
        guard textSize != self.textSize || wrapsLines != self.wrapsLines else {
            return
        }
        let place = textView.firstVisiblePlace
        self.textSize = textSize
        self.wrapsLines = wrapsLines
        setTheText()
        sideways.contentOffset = .zero
        laidOutWidth = 0
        setNeedsLayout()
        layoutIfNeeded()
        textView.show(place)
        drawTheLinesAgain()
    }

    private func drawTheLinesAgain() {
        numbers.setNeedsDisplay()
        mark.setNeedsDisplay()
    }

    func openTheSearch() {
        textView.findInteraction?.presentFindNavigator(showingReplace: false)
    }

    private func setTheText() {
        numbers.textSize = textSize
        textView.setTheText(textSize: textSize, wrapsLines: wrapsLines, left: numbers.neededWidth)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else {
            return
        }
        let isFirst = laidOutWidth == 0 && textView.alpha == 0
        let place = laidOutWidth > 0 && laidOutWidth != bounds.width ? textView.firstVisiblePlace : nil
        laidOutWidth = bounds.width
        sideways.frame = bounds
        mark.frame = bounds
        numbers.frame = CGRect(x: 0, y: 0, width: numbers.neededWidth, height: bounds.height)
        let inset = textView.textContainerInset
        let wide = CGFloat(text.widestLine + 1) * FileFont.columnWidth(ofSize: textSize) + inset.left + inset.right
        textView.frame = CGRect(x: 0, y: 0, width: wrapsLines ? bounds.width : max(bounds.width, wide.rounded(.up)), height: bounds.height)
        sideways.contentSize = textView.frame.size
        drawTheLinesAgain()
        if let place {
            textView.show(place)
        }
        guard isFirst else {
            return
        }
        // Each move needs a layout of its own, and that is not possible during this one.
        DispatchQueue.main.async { [self] in
            textView.show(text.start)
            textView.alpha = 1
            drawTheLinesAgain()
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        numbers.coversTheText = sideways.contentOffset.x != 0
        drawTheLinesAgain()
    }

    // The search selects its result.
    func textViewDidChangeSelection(_ changed: UITextView) {
        DispatchQueue.main.async { [self] in
            showTheResult()
        }
    }

    // UIKit moves to a result with an animation. It guesses the place of a line far down, so the result
    // can still be outside the screen.
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        showTheResult()
    }

    private func showTheResult() {
        guard textView.findInteraction?.isFindNavigatorVisible == true, textView.selectedRange.length > 0 else {
            return
        }
        textView.showTheSelection()
        guard !wrapsLines, let range = textView.selectedTextRange else {
            return
        }
        let place = textView.firstRect(for: range)
        guard !place.isNull, !place.isInfinite else {
            return
        }
        let left = numbers.bounds.width
        let wanted = CGRect(x: place.minX - left, y: 0, width: min(place.width, bounds.width - 2 * left) + 2 * left, height: 1)
        sideways.scrollRectToVisible(wanted, animated: true)
    }
}

private final class LinesView: UITextView {
    private static let padding = CGSize(width: 16, height: 14)
    private static let tries = 10
    // A row that continues a line starts this number of columns after the start of the line.
    private static let columnsOfANextRow = 8
    private static let mostColumnsOfAStart = 24
    private static let mostCharactersForVoiceOver = 500_000

    private let shown: ShownText
    private var roomBetweenTheRows: CGFloat = 0
    private var fontOfTheText = FileFont.font(ofSize: PhoneSettings.standardTextSize)

    init(text: ShownText) {
        shown = text
        super.init(frame: .zero, textContainer: nil)
        isEditable = false
        backgroundColor = .clear
        textContainer.lineFragmentPadding = 0
        alwaysBounceVertical = true
        contentInsetAdjustmentBehavior = .always
        isFindInteractionEnabled = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setTheText(textSize: Int, wrapsLines: Bool, left: CGFloat) {
        roomBetweenTheRows = FileFont.roomBetweenTheRows(ofSize: textSize)
        fontOfTheText = FileFont.font(ofSize: textSize)
        // The room is below each row. So the first row needs half of it above.
        textContainerInset = UIEdgeInsets(top: Self.padding.height + roomBetweenTheRows / 2, left: left, bottom: Self.padding.height, right: Self.padding.width)
        attributedText = attributed(textSize: textSize, wrapsLines: wrapsLines)
    }

    private func attributed(textSize: Int, wrapsLines: Bool) -> NSAttributedString {
        let columnWidth = FileFont.columnWidth(ofSize: textSize)
        let paragraph = paragraphStyle(columns: 0, columnWidth: columnWidth)
        let result = NSMutableAttributedString(string: shown.text, attributes: [
            .font: fontOfTheText,
            .foregroundColor: UIColor(Palette.label),
            .paragraphStyle: paragraph,
        ])
        result.beginEditing()
        for token in shown.tokens {
            result.addAttribute(.foregroundColor, value: UIColor(token.kind.color), range: NSRange(token.range))
        }
        // Only a file with colors has a structure that a next row must follow.
        if wrapsLines, !shown.tokens.isEmpty {
            setTheStartOfTheNextRows(in: result, columnWidth: columnWidth)
        }
        result.endEditing()
        return result
    }

    private func setTheStartOfTheNextRows(in text: NSMutableAttributedString, columnWidth: CGFloat) {
        let units = Array(shown.text.utf16)
        var styles: [Int: NSParagraphStyle] = [:]
        for (index, start) in shown.lineStarts.enumerated() {
            let end = index + 1 < shown.lineStarts.count ? shown.lineStarts[index + 1] : units.count
            var columns = 0
            var place = start
            while place < end, columns < Self.mostColumnsOfAStart, units[place] == 0x20 || units[place] == 0x09 {
                columns += units[place] == 0x09 ? FileFont.columnsOfATab : 1
                place += 1
            }
            let style = styles[columns] ?? paragraphStyle(columns: columns + Self.columnsOfANextRow, columnWidth: columnWidth)
            styles[columns] = style
            text.addAttribute(.paragraphStyle, value: style, range: NSRange(start..<end))
        }
    }

    private func paragraphStyle(columns: Int, columnWidth: CGFloat) -> NSParagraphStyle {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = roomBetweenTheRows
        paragraph.headIndent = CGFloat(columns) * columnWidth
        paragraph.tabStops = []
        paragraph.defaultTabInterval = CGFloat(FileFont.columnsOfATab) * columnWidth
        return paragraph
    }

    // The place of the line of the path on the screen. Nil when it is not there.
    var rowsOfTheMark: ClosedRange<CGFloat>? {
        guard let marked = shown.marked else {
            return nil
        }
        var rows: ClosedRange<CGFloat>?
        eachVisibleLine { place, baselines in
            if place == marked.lowerBound || marked.contains(place) {
                rows = (rows?.lowerBound ?? baselines.lowerBound)...baselines.upperBound
            }
        }
        return rows.map {
            let top = ($0.lowerBound - fontOfTheText.ascender - roomBetweenTheRows / 2).rounded()
            return top...(top + ($0.upperBound - $0.lowerBound + fontOfTheText.lineHeight + roomBetweenTheRows).rounded())
        }
    }

    override func copy(_ sender: Any?) {
        UIPasteboard.general.string = FileText.withoutTheMarks((text as NSString).substring(with: selectedRange))
    }

    // UIKit makes an element for each paragraph of the text. For a log of many MB that takes minutes,
    // and Portal would stand still for a user of VoiceOver.
    override var accessibilityElements: [Any]? {
        get { textStorage.length > Self.mostCharactersForVoiceOver ? [] : super.accessibilityElements }
        set { super.accessibilityElements = newValue }
    }

    private func baseline(of row: NSTextLineFragment, in line: NSTextLayoutFragment) -> CGFloat {
        // For a line with no characters, TextKit gives a place without the room above it.
        guard line.textLineFragments.count > 1 || row.characterRange.length > 1 || line.rangeInElement.isEmpty else {
            return line.layoutFragmentFrame.maxY - (fontOfTheText.lineHeight - fontOfTheText.ascender)
        }
        return line.layoutFragmentFrame.minY + row.typographicBounds.minY + row.glyphOrigin.y
    }

    // Calls `body` with each line on the screen: its first place in the text and the baselines of its
    // first and its last row.
    func eachVisibleLine(_ body: (_ place: Int, _ baselines: ClosedRange<CGFloat>) -> Void) {
        guard let manager = textLayoutManager, let content = manager.textContentManager else {
            return
        }
        let top = contentOffset.y - textContainerInset.top
        let first = manager.textLayoutFragment(for: CGPoint(x: 0, y: max(0, top)))?.rangeInElement.location
        manager.enumerateTextLayoutFragments(from: first ?? manager.documentRange.location, options: [.ensuresLayout]) { fragment in
            guard fragment.layoutFragmentFrame.minY - top < bounds.height else {
                return false
            }
            // A file that ends with the end of a line has one more row, with nothing in it.
            if let first = fragment.textLineFragments.first, let last = fragment.textLineFragments.last(where: { $0.characterRange.length > 0 }) ?? fragment.textLineFragments.first {
                let baselines = (baseline(of: first, in: fragment) - top)...(baseline(of: last, in: fragment) - top)
                body(content.offset(from: manager.documentRange.location, to: fragment.rangeInElement.location), baselines)
            }
            return true
        }
    }

    var firstVisiblePlace: Int {
        var first: Int?
        eachVisibleLine { place, baselines in
            // The row before the first complete row is only partly on the screen.
            if first == nil || baselines.lowerBound <= fontOfTheText.ascender / 2 {
                first = place
            }
        }
        return first ?? 0
    }

    // The view knows the height of a line only after it laid out the line. So the place of a line far
    // down is a guess at first, and each move makes it better.
    func show(_ start: Int, below roomAbove: CGFloat = 0) {
        guard start > 0 || roomAbove > 0, let position = position(from: beginningOfDocument, offset: start) else {
            return
        }
        for _ in 0..<Self.tries {
            layoutIfNeeded()
            // The row before it must not show with its lower half.
            let top = caretRect(for: position).minY - roomBetweenTheRows / 2 - roomAbove
            let end = max(0, contentSize.height - bounds.height + adjustedContentInset.bottom)
            let wanted = min(max(0, top), end)
            guard abs(contentOffset.y - wanted) > 0.5 else {
                return
            }
            contentOffset.y = wanted
        }
    }

    func showTheSelection() {
        guard let range = selectedTextRange else {
            return
        }
        let place = caretRect(for: range.start)
        // The keyboard can cover the lower half.
        if place.minY - roomBetweenTheRows < contentOffset.y || place.maxY > contentOffset.y + bounds.height / 2 {
            show(offset(from: beginningOfDocument, to: range.start), below: bounds.height / 4)
        }
    }
}

// The soft color behind the line of the path, over the full width. The text view corrects the places of
// its lines while it moves. So this view asks for the place each time it draws.
private final class LineMark: UIView {
    weak var textView: LinesView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ area: CGRect) {
        guard let rows = textView?.rowsOfTheMark else {
            return
        }
        UIColor(Palette.selectedRow).setFill()
        UIBezierPath(rect: CGRect(x: 0, y: rows.lowerBound, width: bounds.width, height: rows.upperBound - rows.lowerBound)).fill()
    }
}

// The numbers stay at their place when the text moves to the side.
private final class LineNumbers: UIView {
    private static let left: CGFloat = 8
    private static let right: CGFloat = 12
    private static let fewestDigits = 2

    var text: ShownText?
    var textSize = PhoneSettings.standardTextSize
    weak var textView: LinesView?
    // Only a text that moved to the side is below the numbers. The search of iOS makes the text view
    // darker, and that must show here too.
    var coversTheText = false {
        didSet {
            backgroundColor = coversTheText ? UIColor(Palette.windowBackground) : .clear
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var neededWidth: CGFloat {
        let digits = max(Self.fewestDigits, String(text?.lineStarts.count ?? 0).count)
        // One digit of room, as in the drawing.
        return (Self.left + CGFloat(digits) * FileFont.columnWidth(ofSize: textSize) + Self.right).rounded(.up) + 9
    }

    override func draw(_ area: CGRect) {
        guard let text, let textView else {
            return
        }
        if coversTheText, let rows = textView.rowsOfTheMark {
            UIColor(Palette.selectedRow).setFill()
            UIBezierPath(rect: CGRect(x: 0, y: rows.lowerBound, width: bounds.width, height: rows.upperBound - rows.lowerBound)).fill()
        }
        let font = FileFont.font(ofSize: textSize)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor(Palette.tertiaryLabel)]
        textView.eachVisibleLine { place, baselines in
            guard let line = text.line(startingAt: place) else {
                return
            }
            let number = String(line) as NSString
            let width = number.size(withAttributes: attributes).width
            number.draw(at: CGPoint(x: bounds.width - Self.right - width, y: baselines.lowerBound - font.ascender), withAttributes: attributes)
        }
    }
}
