import SwiftUI
import UIKit

/// Camera feed, the map layer, and the overlay, redrawn every frame.
final class ViewportView: UIView {
    let model: AppModel
    private let orientation = OrientationSource()
    private let cameraController = CameraController()
    private let background = GradientView()
    private let preview: CameraPreviewView
    private let globe = GlobeView()
    private let overlay = OverlayView()
    private var link: CADisplayLink?
    private var mapFill: CGFloat = 0
    private var mapLines: CGFloat = 0
    private var lastTick: CFTimeInterval = 0
    private var optics = (imageSize: CameraController.fallbackImage, fovDegrees: CameraController.fallbackFOV)

    init(model: AppModel) {
        self.model = model
        preview = CameraPreviewView(session: cameraController.session)
        super.init(frame: .zero)
        backgroundColor = .black
        for v in [background, preview, globe, overlay] as [UIView] {
            v.frame = bounds
            v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(v)
        }
        overlay.model = model

        overlay.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        overlay.addGestureRecognizer(pan)

        cameraController.onOptics = { [weak self] size, fov in self?.optics = (size, fov) }
        orientation.start()
        #if DEBUG
        let d = UserDefaults.standard
        if d.object(forKey: "demoDown") != nil { orientation.pitch = -d.double(forKey: "demoDown") * .pi / 180 }
        if d.object(forKey: "demoYaw") != nil { orientation.yaw = d.double(forKey: "demoYaw") * .pi / 180 }
        #endif
        #if !targetEnvironment(simulator)
        cameraController.start()
        #endif

        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link

        NotificationCenter.default.addObserver(self, selector: #selector(pause), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(resume), name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit { link?.invalidate() }

    @objc private func pause() { link?.isPaused = true; cameraController.stop(); orientation.stop() }
    @objc private func resume() { link?.isPaused = false; cameraController.resume(); orientation.start() }

    @objc private func tick() {
        guard bounds.width > 0 else { return }
        if let link { PerfMonitor.shared.frame(link) }
        let focal = ViewCamera.focalLength(viewSize: bounds.size, imageSize: optics.imageSize, fovDegrees: optics.fovDegrees)
        let cam = ViewCamera(enuToDevice: orientation.current(), size: bounds.size, focal: focal)

        // Crossfade between map modes instead of switching.
        let now = CACurrentMediaTime()
        let k = CGFloat(1 - exp(-min(max(now - lastTick, 0), 0.1) * 11))
        lastTick = now
        func ease(_ v: CGFloat, to target: CGFloat) -> CGFloat {
            let n = v + (target - v) * k
            return abs(target - n) < 0.004 ? target : n
        }
        mapFill = ease(mapFill, to: model.mapMode == .full ? 1 : 0)
        mapLines = ease(mapLines, to: model.mapMode == .none ? 0 : 1)

        globe.camera = cam
        globe.fill = mapFill
        globe.lines = mapLines
        overlay.mapLabelAmount = mapFill
        globe.setGlobe(model.globe, frame: model.localFrame, version: model.geometryVersion)
        globe.setNeedsDisplay()

        overlay.camera = cam
        overlay.setNeedsDisplay()
    }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        let p = g.location(in: overlay)
        if model.searchOpen || model.settingsOpen {
            withAnimation(.ui) {
                model.searchOpen = false
                model.settingsOpen = false
            }
            return
        }
        model.select(overlay.hit(p))
    }

    /// Without motion sensors, drag to look around.
    @objc private func panned(_ g: UIPanGestureRecognizer) {
        guard !orientation.usesMotion else { return }
        let t = g.translation(in: overlay)
        g.setTranslation(.zero, in: overlay)
        let focal = Double(ViewCamera.focalLength(viewSize: bounds.size, imageSize: optics.imageSize, fovDegrees: optics.fovDegrees))
        orientation.yaw -= Double(t.x) / focal
        orientation.pitch = min(max(orientation.pitch + Double(t.y) / focal, -.pi / 2 + 0.001), .pi / 2 - 0.001)
    }
}

/// Stands in for the camera where there is none (the simulator): a dark gradient.
final class GradientView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }
    override init(frame: CGRect) {
        super.init(frame: frame)
        let g = layer as! CAGradientLayer
        g.colors = [UIColor(hex: 0x1b2533).cgColor, UIColor(hex: 0x0d1117).cgColor, UIColor(hex: 0x05070a).cgColor]
        g.locations = [0, 0.5, 1]
    }
    required init?(coder: NSCoder) { fatalError() }
}

struct Viewport: UIViewRepresentable {
    let model: AppModel
    func makeUIView(context: Context) -> ViewportView { ViewportView(model: model) }
    func updateUIView(_ uiView: ViewportView, context: Context) {}
}
