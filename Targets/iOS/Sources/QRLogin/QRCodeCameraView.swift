import AVFoundation
import SwiftUI
import UIKit

// iOS only. The camera scanner for QR code login: AVFoundation's AVCaptureMetadataOutput with
// the `.qr` type. No other target has a scanner or asks for camera access.

/// Whether this app can use the camera.
enum CameraAccess: Equatable, Sendable {
    case checking
    case authorized
    case denied
    /// No camera (the Simulator, some iPads) or it couldn't start.
    case unavailable

    /// Asks for camera access if the user hasn't decided yet.
    static func resolve() async -> CameraAccess {
        guard AVCaptureDevice.default(for: .video) != nil else { return .unavailable }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return .authorized
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .video) ? .authorized : .denied
        case .denied, .restricted:
            return .denied
        @unknown default:
            return .denied
        }
    }
}

/// A full-bleed camera preview that reports the text of every QR code it sees.
struct QRCodeCameraView: UIViewControllerRepresentable {
    /// Whether the capture session should run. Set to `false` once signed in.
    var isRunning: Bool
    let onCode: @MainActor (String) -> Void
    let onUnavailable: @MainActor () -> Void

    func makeUIViewController(context: Context) -> QRCodeCameraController {
        let controller = QRCodeCameraController()
        controller.onCode = onCode
        controller.onUnavailable = onUnavailable
        controller.wantsRunning = isRunning
        return controller
    }

    func updateUIViewController(_ controller: QRCodeCameraController, context: Context) {
        controller.onCode = onCode
        controller.onUnavailable = onUnavailable
        controller.wantsRunning = isRunning
    }

    static func dismantleUIViewController(_ controller: QRCodeCameraController, coordinator: ()) {
        controller.wantsRunning = false
    }
}

/// Owns the `AVCaptureSession`. Starting and stopping block, so they run on a private serial
/// queue, never the main thread.
final class QRCaptureSession: @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.usepinger.notifier.qr-capture")

    func start() {
        queue.async {
            if !self.session.isRunning { self.session.startRunning() }
        }
    }

    func stop() {
        queue.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }
}

final class QRCodeCameraController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: (@MainActor (String) -> Void)?
    var onUnavailable: (@MainActor () -> Void)?
    /// Runs the session while the view is on screen and this is `true`.
    var wantsRunning = true {
        didSet { updateRunning() }
    }

    private let capture = QRCaptureSession()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var isConfigured = false
    private var isVisible = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        isConfigured = configure()
        if !isConfigured {
            let onUnavailable = onUnavailable
            Task { @MainActor in onUnavailable?() }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isVisible = true
        updateRunning()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        isVisible = false
        updateRunning()
    }

    private func configure() -> Bool {
        let session = capture.session
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device)
        else { return false }

        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(input) else { return false }
        session.addInput(input)

        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { return false }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        guard output.availableMetadataObjectTypes.contains(.qr) else { return false }
        output.metadataObjectTypes = [.qr]

        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        previewLayer = layer
        return true
    }

    private func updateRunning() {
        guard isConfigured else { return }
        if wantsRunning && isVisible {
            capture.start()
        } else {
            capture.stop()
        }
    }

    // MARK: AVCaptureMetadataOutputObjectsDelegate

    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        let codes = metadataObjects.compactMap { object -> String? in
            guard object.type == .qr else { return nil }
            return (object as? AVMetadataMachineReadableCodeObject)?.stringValue
        }
        guard !codes.isEmpty else { return }
        // The delegate queue is `.main`.
        MainActor.assumeIsolated {
            guard wantsRunning else { return }
            for code in codes { onCode?(code) }
        }
    }
}
