import QuickLook
import SwiftUI
import UIKit
import WebKit

// MARK: - An image

struct ZoomingImage: UIViewRepresentable {
    let image: UIImage
    let name: String

    func makeUIView(context: Context) -> ZoomView {
        ZoomView(image: image, name: name)
    }

    func updateUIView(_ view: ZoomView, context: Context) {}
}

// The image fits the screen first. Two fingers and a double tap make it larger.
final class ZoomView: UIScrollView, UIScrollViewDelegate {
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
struct DrawingView: UIViewRepresentable {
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

struct QuickLookView: UIViewControllerRepresentable {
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
