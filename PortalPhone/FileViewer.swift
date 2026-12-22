import HavenClient
import QuickLook
import SwiftUI
import UIKit
import WebKit

// A file of the Mac with Haven that the user opened in a session, with the line of its path.
struct ShownFile: Identifiable {
    let file: OpenedFile
    let line: Int?

    var id: UUID { file.id }
}

// The screens "Session · iPhone · File · Image" and "Session · iPhone · File · Text". The file is a
// copy, and it goes away with this screen.
struct FileViewer: View {
    @Environment(\.dismiss) private var dismiss
    let shown: ShownFile
    // Nil while Portal reads the file.
    @State private var content: Content?

    fileprivate enum Content {
        // `marked` has the characters of the line of the path. Nil for a path without a line.
        case text(String, start: Int, marked: Range<Int>?)
        case image(UIImage)
        // An SVG.
        case drawing(Data)
        // The parts of iOS for a document, a sound and a video.
        case quickLook
        case unknown
    }

    var body: some View {
        VStack(spacing: 0) {
            bar
            Rectangle()
                .fill(Palette.separator)
                .frame(height: 1)
                .ignoresSafeArea(edges: .horizontal)
            area
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Palette.windowBackground)
        .designTextColors()
        .tint(Palette.accent)
        .task {
            content = await Content.read(shown)
        }
        .onDisappear {
            shown.file.remove()
        }
    }

    private var bar: some View {
        HStack(spacing: 8) {
            Button {
                dismiss()
            } label: {
                BarIcon(icon: .x)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Close")
            VStack(spacing: 2) {
                Text(shown.file.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.label)
                    // The end of a name tells the kind of the file.
                    .truncationMode(.middle)
                Text(shown.file.size.asFileSize)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.secondaryLabel)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            ShareLink(item: shown.file.url) {
                BarIcon(icon: .share)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Share")
        }
        .padding(.horizontal, 12)
        .frame(height: 52)
    }

    @ViewBuilder private var area: some View {
        switch content {
        case .text(let text, let start, let marked):
            FileTextView(text: text, start: start, marked: marked)
                .ignoresSafeArea(edges: .bottom)
        case .image(let image):
            ZoomingImage(image: image, name: shown.file.name)
                .background(Palette.listBackground)
                .ignoresSafeArea(edges: .bottom)
        case .drawing(let drawing):
            DrawingView(drawing: drawing)
                .background(Palette.listBackground)
                .ignoresSafeArea(edges: .bottom)
        case .quickLook:
            QuickLookView(url: shown.file.url)
                .ignoresSafeArea(edges: .bottom)
        case .unknown:
            VStack(spacing: 14) {
                Icon(.file, size: 44)
                    .foregroundStyle(Palette.tertiaryLabel)
                Text("Portal can't show this kind of file, but you can still share it.")
                    .font(.system(size: 15))
                    .foregroundStyle(Palette.secondaryLabel)
                    .multilineTextAlignment(.center)
            }
            .padding(32)
        case nil:
            Spinner(size: 20)
        }
    }
}

// A button of 34 points, as in the drawing. A finger needs more room.
private struct BarIcon: View {
    let icon: ImageResource

    var body: some View {
        Icon(icon, size: 18)
            .foregroundStyle(Palette.label)
            .frame(width: 34, height: 34)
            .background(Palette.neutralFill, in: Circle())
            .contentShape(Rectangle().inset(by: -8))
    }
}

extension FileViewer.Content {
    static func read(_ shown: ShownFile) async -> Self {
        let url = shown.file.url
        let line = shown.line
        // Away from the main thread: a large file takes some time.
        let content = await Task.detached(priority: .userInitiated) { () -> Self in
            switch FileContent(of: url) {
            // The user wants to see the drawing, and not the numbers in it.
            case .text(let text) where FileText.isASVG(text):
                return .drawing(Data(text.utf8))
            case .text(let text):
                let shown = FileText.forTheScreen(text)
                return .text(
                    shown,
                    start: FileText.start(ofLine: line ?? 1, in: shown),
                    marked: line.flatMap { FileText.characters(ofLine: $0, in: shown) }
                )
            case .image:
                return FileImage.load(url).map { .image(UIImage(cgImage: $0)) } ?? .unknown
            case .other:
                return .quickLook
            }
        }.value
        guard case .quickLook = content else {
            return content
        }
        return QLPreviewController.canPreview(url as NSURL) ? .quickLook : .unknown
    }
}

// MARK: - A text

private struct FileTextView: UIViewRepresentable {
    let text: String
    // The place of the line that must be at the top.
    let start: Int
    let marked: Range<Int>?

    func makeUIView(context: Context) -> TextViewAtALine {
        TextViewAtALine(text: text, start: start, marked: marked)
    }

    func updateUIView(_ view: TextViewAtALine, context: Context) {}
}

private final class TextViewAtALine: UITextView {
    // The font of iOS is wider than the font of the drawing. At this size, a row has the same number
    // of characters as in the drawing.
    private static let font = UIFont.monospacedSystemFont(ofSize: 11.6, weight: .regular)
    private static let lineHeight: CGFloat = 19.2
    // UIKit gives the font a whole number of points.
    private static let roomBetweenTheRows = lineHeight - font.lineHeight.rounded(.up)
    private static let padding = CGSize(width: 16, height: 14)
    private static let tries = 10

    private static let mostCharactersForVoiceOver = 500_000

    private var start: Int?
    private let marked: Range<Int>?
    // The soft color behind the line of the path, over the full width.
    private let mark = UIView()
    private var sizesOfTheMark: [CGSize] = []

    init(text: String, start: Int, marked: Range<Int>?) {
        self.marked = marked
        super.init(frame: .zero, textContainer: nil)
        self.start = start
        mark.backgroundColor = UIColor(Palette.selectedRow)
        mark.isUserInteractionEnabled = false
        insertSubview(mark, at: 0)
        isEditable = false
        backgroundColor = UIColor(Palette.windowBackground)
        // The room is below each row. So the first row needs half of it above.
        textContainerInset = UIEdgeInsets(top: Self.padding.height + Self.roomBetweenTheRows / 2, left: Self.padding.width, bottom: Self.padding.height, right: Self.padding.width)
        textContainer.lineFragmentPadding = 0
        alwaysBounceVertical = true
        isFindInteractionEnabled = true
        // The view must not show the start of the file before it goes to the line.
        alpha = start > 0 ? 0 : 1

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = Self.roomBetweenTheRows
        attributedText = NSAttributedString(string: text, attributes: [
            .font: Self.font,
            .foregroundColor: UIColor(Palette.label),
            .paragraphStyle: paragraph,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.height > 0, bounds.width > 0 else {
            return
        }
        placeTheMark()
        guard let start else {
            return
        }
        self.start = nil
        // Each move needs a layout of its own, and that is not possible during this one.
        DispatchQueue.main.async { [self] in
            show(start)
            alpha = 1
        }
    }

    // The place of a line changes when the iPhone turns, and when the view knows the height of more
    // lines before it. The size of the text or of the view then changes too.
    private func placeTheMark() {
        let sizes = [bounds.size, contentSize]
        guard
            sizes != sizesOfTheMark,
            let marked,
            let first = position(from: beginningOfDocument, offset: marked.lowerBound),
            let last = position(from: first, offset: marked.count)
        else {
            return
        }
        sizesOfTheMark = sizes
        let top = caretRect(for: first).minY - Self.roomBetweenTheRows / 2
        let bottom = caretRect(for: last).maxY + Self.roomBetweenTheRows / 2
        mark.frame = CGRect(x: 0, y: top, width: bounds.width, height: bottom - top)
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

    // The view knows the height of a line only after it laid out the line. So the place of a line far
    // down is a guess at first, and each move makes it better.
    private func show(_ start: Int) {
        guard start > 0, let position = position(from: beginningOfDocument, offset: start) else {
            return
        }
        for _ in 0..<Self.tries {
            layoutIfNeeded()
            // The row before it must not show with its lower half.
            let top = caretRect(for: position).minY - Self.roomBetweenTheRows / 2
            let end = max(0, contentSize.height - bounds.height + adjustedContentInset.bottom)
            let wanted = min(max(0, top), end)
            guard abs(contentOffset.y - wanted) > 0.5 else {
                return
            }
            contentOffset.y = wanted
        }
    }
}

// MARK: - An image

private struct ZoomingImage: UIViewRepresentable {
    let image: UIImage
    let name: String

    func makeUIView(context: Context) -> ZoomView {
        ZoomView(image: image, name: name)
    }

    func updateUIView(_ view: ZoomView, context: Context) {}
}

// The image fits the screen first. Two fingers and a double tap make it larger.
private final class ZoomView: UIScrollView, UIScrollViewDelegate {
    private static let largestPixel: CGFloat = 4

    private let imageView: UIImageView
    private var fittedSize = CGSize.zero

    init(image: UIImage, name: String) {
        imageView = UIImageView(image: image)
        super.init(frame: .zero)
        delegate = self
        contentInsetAdjustmentBehavior = .never
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        imageView.isAccessibilityElement = true
        imageView.accessibilityLabel = name
        addSubview(imageView)
        contentSize = imageView.bounds.size
        let tap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped))
        tap.numberOfTapsRequired = 2
        addGestureRecognizer(tap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        imageView
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != fittedSize, bounds.width > 0, bounds.height > 0 {
            fittedSize = bounds.size
            fit()
        }
        center()
    }

    // The image has one point for each pixel. A small image such as an icon stays at that size.
    private func fit() {
        let size = imageView.image?.size ?? .zero
        guard size.width > 0, size.height > 0 else {
            return
        }
        let showsAll = zoomScale == minimumZoomScale
        let fitted = min(bounds.width / size.width, bounds.height / size.height, 1)
        minimumZoomScale = fitted
        maximumZoomScale = max(Self.largestPixel, fitted * Self.largestPixel)
        zoomScale = showsAll ? fitted : max(zoomScale, fitted)
    }

    private func center() {
        contentInset = UIEdgeInsets(
            top: max(0, (bounds.height - contentSize.height) / 2),
            left: max(0, (bounds.width - contentSize.width) / 2),
            bottom: 0,
            right: 0
        )
    }

    @objc private func doubleTapped(_ tap: UITapGestureRecognizer) {
        guard zoomScale <= minimumZoomScale * 1.01 else {
            setZoomScale(minimumZoomScale, animated: true)
            return
        }
        let scale = min(maximumZoomScale, max(1, minimumZoomScale * 2.5))
        let point = tap.location(in: imageView)
        let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
        zoom(to: CGRect(origin: CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2), size: size), animated: true)
    }
}

// MARK: - A drawing

// Quick Look shows an SVG very small in a corner. This shows it as large as the screen. As an image in a
// page, an SVG runs no script and loads nothing.
private struct DrawingView: UIViewRepresentable {
    let drawing: Data

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.loadHTMLString("""
            <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=8">
            <body style="margin: 0"><img style="width: 100vw; height: 100vh; padding: 16px; box-sizing: border-box; object-fit: contain" \
            src="data:image/svg+xml;base64,\(drawing.base64EncodedString())">
            """, baseURL: nil)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}
}

// MARK: - A document, a sound or a video

private struct QuickLookView: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator {
        Coordinator(url: url)
    }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let preview = QLPreviewController()
        preview.dataSource = context.coordinator
        return preview
    }

    func updateUIViewController(_ preview: QLPreviewController, context: Context) {}

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        private let url: URL

        init(url: URL) {
            self.url = url
        }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
            1
        }

        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem {
            url as NSURL
        }
    }
}
