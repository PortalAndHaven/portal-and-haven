@preconcurrency import AVFoundation
import SwiftUI
import UIKit

// The live image of the camera. It reports the text of the first QR code that it sees.
struct QRScanner: UIViewRepresentable {
    let onCode: (String) -> Void

    func makeUIView(context: Context) -> QRScannerView {
        QRScannerView(onCode: onCode)
    }

    func updateUIView(_ view: QRScannerView, context: Context) {}

    static func dismantleUIView(_ view: QRScannerView, coordinator: ()) {
        view.stop()
    }

    // False on a device without a camera, such as the simulator.
    static var hasCamera: Bool {
        AVCaptureDevice.default(for: .video) != nil
    }
}

final class QRScannerView: UIView, AVCaptureMetadataOutputObjectsDelegate {
    override static var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    private let session = AVCaptureSession()
    // The start and the stop of the camera take time. So they are not on the main thread.
    private let cameraQueue = DispatchQueue(label: "portal.camera")
    private let onCode: (String) -> Void
    private var hasReported = false
    // The angle that keeps the image upright when the user turns the iPhone.
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?

    init(onCode: @escaping (String) -> Void) {
        self.onCode = onCode
        super.init(frame: .zero)
        backgroundColor = .black

        let preview = layer as? AVCaptureVideoPreviewLayer
        preview?.session = session
        preview?.videoGravity = .resizeAspectFill

        guard let camera = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else {
            return
        }
        session.addInput(input)
        followTheRotation(of: camera, in: preview)

        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else {
            return
        }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]

        let session = session
        cameraQueue.async {
            session.startRunning()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // Without this, the image is turned 90 degrees when the user holds the iPhone in landscape.
    private func followTheRotation(of camera: AVCaptureDevice, in preview: AVCaptureVideoPreviewLayer?) {
        let coordinator = AVCaptureDevice.RotationCoordinator(device: camera, previewLayer: preview)
        rotation = coordinator
        rotationObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { [weak self] coordinator, _ in
            let angle = coordinator.videoRotationAngleForHorizonLevelPreview
            Task { @MainActor in
                self?.turnPreview(to: angle)
            }
        }
    }

    private func turnPreview(to angle: CGFloat) {
        guard let connection = (layer as? AVCaptureVideoPreviewLayer)?.connection, connection.isVideoRotationAngleSupported(angle) else {
            return
        }
        connection.videoRotationAngle = angle
    }

    func stop() {
        let session = session
        cameraQueue.async {
            session.stopRunning()
        }
    }

    nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard let text = objects.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }).first else {
            return
        }
        MainActor.assumeIsolated {
            guard !hasReported else {
                return
            }
            hasReported = true
            stop()
            onCode(text)
        }
    }
}

// What iOS says about the camera for Portal.
enum CameraAccess {
    case notAsked
    case allowed
    case refused

    static var current: CameraAccess {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: .allowed
        case .notDetermined: .notAsked
        default: .refused
        }
    }

    // iOS shows its question one time. After that, only the Settings app changes the answer.
    static func ask() async -> CameraAccess {
        await AVCaptureDevice.requestAccess(for: .video) ? .allowed : .refused
    }
}
