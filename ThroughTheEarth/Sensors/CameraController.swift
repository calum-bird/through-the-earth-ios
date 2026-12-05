import AVFoundation
import UIKit

/// Back wide camera into a preview layer. Reports the image size and field of view so the
/// overlay can use the real optics instead of a guess.
final class CameraController {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "camera.session")

    /// Portrait image size in pixels and the field of view along its long side, once known.
    private(set) var optics: (imageSize: CGSize, fovDegrees: Double)?
    var onOptics: ((CGSize, Double) -> Void)?

    /// The prototype's assumption, used until (or unless) a real camera reports its optics.
    static let fallbackFOV = 67.0
    static let fallbackImage = CGSize(width: 3024, height: 4032)

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: configure()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in if ok { self.configure() } }
        default: break
        }
    }

    func stop() { queue.async { self.session.stopRunning() } }
    func resume() { queue.async { if !self.session.inputs.isEmpty { self.session.startRunning() } } }

    private func configure() {
        queue.async {
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: device) else { return }
            self.session.beginConfiguration()
            self.session.sessionPreset = .high
            if self.session.canAddInput(input) { self.session.addInput(input) }
            self.session.commitConfiguration()
            try? device.lockForConfiguration()
            device.videoZoomFactor = 1
            device.unlockForConfiguration()

            let dims = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
            // Formats are described in landscape; the app is portrait.
            let size = CGSize(width: CGFloat(min(dims.width, dims.height)), height: CGFloat(max(dims.width, dims.height)))
            let fov = Double(device.activeFormat.videoFieldOfView)
            self.session.startRunning()
            DispatchQueue.main.async {
                self.optics = (size, fov)
                self.onOptics?(size, fov)
            }
        }
    }
}

/// A view whose layer is the camera preview, aspect-fill.
final class CameraPreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

    init(session: AVCaptureSession) {
        super.init(frame: .zero)
        previewLayer.session = session
        previewLayer.videoGravity = .resizeAspectFill
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) { fatalError() }
}
