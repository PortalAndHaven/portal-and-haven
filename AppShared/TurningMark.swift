#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
import SwiftUI

// A picture that turns for as long as it shows: the mark of a session that works, or the wait
// sign. Core Animation turns it, outside the app. So a step needs no work of the app.
//
// Do not turn a mark with a `TimelineView`. Each step then starts a layout of the whole window, for
// each mark. With some sessions that worked, the keys of the user had to wait for that.
struct TurningMark: View {
    enum Picture: Hashable {
        // Eight steps in each second.
        case rays
        // The icon `loader-circle`. It turns with no steps.
        case loader
    }

    let picture: Picture
    let size: CGFloat

    var body: some View {
        TurningLayer(picture: picture, size: size)
            .frame(width: size, height: size)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// The rays of a session that works, with the sizes of the design in its square of 20 by 20.
nonisolated enum WorkingRays {
    static let count = 8

    // Each step turns the rays one place, in the direction of a clock.
    static func path(of ray: Int, turnedBy steps: Int, size: CGFloat) -> CGPath {
        let scale = size / 20
        let angle = CGFloat(ray + steps) * 2 * .pi / CGFloat(count)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: size / 2 + cos(angle) * 2.8 * scale, y: size / 2 + sin(angle) * 2.8 * scale))
        path.addLine(to: CGPoint(x: size / 2 + cos(angle) * 6.1 * scale, y: size / 2 + sin(angle) * 6.1 * scale))
        return path
    }

    static func lineWidth(size: CGFloat) -> CGFloat {
        1.5 * size / 20
    }

    static func opacity(of ray: Int) -> Double {
        1 - Double(ray) * 0.1
    }
}

// How one mark looks: its picture, its size in points, the pixels of the screen for each point, and
// its color.
private struct TurningLook: Hashable {
    let picture: TurningMark.Picture
    let size: CGFloat
    let scale: CGFloat
    let color: Color.Resolved

    // Many rows show the same mark, so they share its pictures. There are only a few looks: light
    // and dark, for each kind of screen.
    private static var drawn: [TurningLook: [CGImage]] = [:]

    // One picture for each step of the rays. The other mark has one picture.
    private var pictures: [CGImage] {
        if let pictures = Self.drawn[self] {
            return pictures
        }
        let pictures = switch picture {
        case .rays: (0..<WorkingRays.count).compactMap { steps in image { drawRays(turnedBy: steps, in: $0) } }
        case .loader: [image(drawLoader)].compactMap(\.self)
        }
        Self.drawn[self] = pictures
        return pictures
    }

    func apply(to layer: CALayer) {
        let pictures = pictures
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = pictures.first
        layer.contentsScale = scale
        layer.add(turn(through: pictures, of: layer), forKey: "turn")
        CATransaction.commit()
    }

    // One turn in each second, without an end. All marks count from the same moment, so they turn
    // together.
    private func turn(through pictures: [CGImage], of layer: CALayer) -> CAAnimation {
        let turn: CAPropertyAnimation
        switch picture {
        case .rays:
            let steps = CAKeyframeAnimation(keyPath: "contents")
            steps.values = pictures
            steps.keyTimes = (0...pictures.count).map { NSNumber(value: Double($0) / Double(pictures.count)) }
            steps.calculationMode = .discrete
            turn = steps
        case .loader:
            let circle = CABasicAnimation(keyPath: "transform.rotation.z")
            circle.fromValue = 0
            circle.toValue = 2 * Double.pi
            // A screen can show 240 pictures in a second. This small sign needs no more than 60.
            circle.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            turn = circle
        }
        turn.duration = 1
        turn.repeatCount = .infinity
        turn.beginTime = 1
        turn.isRemovedOnCompletion = false
        return turn
    }

    // MARK: - The pictures

    // The point (0, 0) is at the top left, as in the designs.
    private func image(_ draw: (CGContext) -> Void) -> CGImage? {
        let pixels = Int((size * scale).rounded(.up))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
            data: nil,
            width: pixels,
            height: pixels,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        context.translateBy(x: 0, y: CGFloat(pixels))
        context.scaleBy(x: scale, y: -scale)
        draw(context)
        return context.makeImage()
    }

    private func drawRays(turnedBy steps: Int, in context: CGContext) {
        context.setLineCap(.round)
        context.setLineWidth(WorkingRays.lineWidth(size: size))
        context.setStrokeColor(color.cgColor)
        for ray in 0..<WorkingRays.count {
            context.setAlpha(WorkingRays.opacity(of: ray))
            context.addPath(WorkingRays.path(of: ray, turnedBy: steps, size: size))
            context.strokePath()
        }
    }

    private func drawLoader(in context: CGContext) {
        let box = CGRect(x: 0, y: 0, width: size, height: size)
        #if canImport(AppKit)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        NSImage(resource: .loaderCircle).draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
        #else
        UIGraphicsPushContext(context)
        UIImage(resource: .loaderCircle).draw(in: box)
        UIGraphicsPopContext()
        #endif
        // The icon gives the shape, and this gives its color.
        context.setBlendMode(.sourceIn)
        context.setFillColor(color.cgColor)
        context.fill(box)
    }
}

#if canImport(AppKit)
private struct TurningLayer: NSViewRepresentable {
    let picture: TurningMark.Picture
    let size: CGFloat

    func makeNSView(context: Context) -> TurningLayerView {
        TurningLayerView(picture: picture, size: size)
    }

    func updateNSView(_ view: TurningLayerView, context: Context) {
        view.color = Palette.secondaryLabel.resolve(in: context.environment)
    }
}

private final class TurningLayerView: NSView {
    private let picture: TurningMark.Picture
    private let size: CGFloat
    private let mark = CALayer()
    private var shown: TurningLook?
    var color: Color.Resolved? {
        didSet {
            showTheLook()
        }
    }

    init(picture: TurningMark.Picture, size: CGFloat) {
        self.picture = picture
        self.size = size
        super.init(frame: CGRect(x: 0, y: 0, width: size, height: size))
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        mark.frame = CGRect(x: 0, y: 0, width: size, height: size)
        layer?.addSublayer(mark)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // A positive angle then turns to the right, as on the iPhone.
    override var isFlipped: Bool {
        true
    }

    // Each click goes to the row of the mark.
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        showTheLook()
    }

    // The window moved to a screen with more or fewer pixels for each point.
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        showTheLook()
    }

    private func showTheLook() {
        guard let window, let color else {
            return
        }
        let look = TurningLook(picture: picture, size: size, scale: window.backingScaleFactor, color: color)
        if look != shown {
            shown = look
            look.apply(to: mark)
        }
    }
}
#else
private struct TurningLayer: UIViewRepresentable {
    let picture: TurningMark.Picture
    let size: CGFloat

    func makeUIView(context: Context) -> TurningLayerView {
        TurningLayerView(picture: picture, size: size)
    }

    func updateUIView(_ view: TurningLayerView, context: Context) {
        view.color = Palette.secondaryLabel.resolve(in: context.environment)
        view.scale = context.environment.displayScale
    }
}

private final class TurningLayerView: UIView {
    private let picture: TurningMark.Picture
    private let size: CGFloat
    private let mark = CALayer()
    private var shown: TurningLook?
    var color: Color.Resolved? {
        didSet {
            showTheLook()
        }
    }
    var scale: CGFloat? {
        didSet {
            showTheLook()
        }
    }

    init(picture: TurningMark.Picture, size: CGFloat) {
        self.picture = picture
        self.size = size
        super.init(frame: CGRect(x: 0, y: 0, width: size, height: size))
        isUserInteractionEnabled = false
        mark.frame = CGRect(x: 0, y: 0, width: size, height: size)
        layer.addSublayer(mark)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func showTheLook() {
        guard let color, let scale else {
            return
        }
        let look = TurningLook(picture: picture, size: size, scale: scale, color: color)
        if look != shown {
            shown = look
            look.apply(to: mark)
        }
    }
}
#endif
