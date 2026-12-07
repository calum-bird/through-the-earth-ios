import SwiftUI
import UIKit
import simd

/// Camera feed, the map layer, and the overlay. Redrawn only when something on screen would change.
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

    // Stillness: while the phone holds within `stillAngle` of where it settled, nothing is redrawn.
    // That keeps a steady phone's labels perfectly still and costs almost no CPU.
    private static let stillAngle: Float = 0.0012      // radians, about 1.4 pt on screen
    private static let settleTime: CFTimeInterval = 0.3
    private var anchor: simd_quatf?
    private var shown: simd_quatf?
    private var movingUntil: CFTimeInterval = 0
    private var catchUpFrames = 0
    private var lastDrawn: DrawnState?

    /// Everything besides orientation that changes what is on screen.
    private struct DrawnState: Equatable {
        var mapMode: MapMode
        var geometryVersion: Int
        var cutoffCount: Int
        var selected: Int?
        var focused: Int?
        var size: CGSize
        var focal: Float
        var mapFill: CGFloat
        var mapLines: CGFloat
        var guess: GuessState?
        var aimBelowHorizon: Bool
        var skyVersion: Int
    }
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
        link.add(to: .main, forMode: .common)
        self.link = link
        updateFrameRate()
        NotificationCenter.default.addObserver(self, selector: #selector(powerChanged), name: .NSProcessInfoPowerStateDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(powerChanged), name: ProcessInfo.thermalStateDidChangeNotification, object: nil)

        NotificationCenter.default.addObserver(self, selector: #selector(pause), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(resume), name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit { link?.invalidate() }

    /// 60 fps normally; 30 when the phone is hot or in Low Power Mode.
    /// (`-perfFrameRate 30` or `60` forces one, for testing and measuring.)
    private func updateFrameRate() {
        let info = ProcessInfo.processInfo
        let forced = UserDefaults.standard.integer(forKey: "perfFrameRate")
        let slow = forced == 0
            ? info.isLowPowerModeEnabled || info.thermalState == .serious || info.thermalState == .critical
            : forced <= 30
        link?.preferredFrameRateRange = slow ? CAFrameRateRange(minimum: 30, maximum: 30, preferred: 30)
                                             : CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
    }

    @objc private func powerChanged() {
        DispatchQueue.main.async { [weak self] in self?.updateFrameRate() }
    }

    @objc private func pause() { link?.isPaused = true; cameraController.stop(); orientation.stop() }
    @objc private func resume() { link?.isPaused = false; cameraController.resume(); orientation.start() }

    @objc private func tick() {
        guard bounds.width > 0 else { return }
        if let link { PerfMonitor.shared.frame(link) }
        let focal = ViewCamera.focalLength(viewSize: bounds.size, imageSize: optics.imageSize, fovDegrees: optics.fovDegrees)
        let now = CACurrentMediaTime()

        // Follow the phone while it moves; hold the last drawn orientation once it settles.
        let target = simd_quatf(orientation.current())
        if anchor.map({ ViewportView.angle($0, target) > ViewportView.stillAngle }) ?? true {
            if now >= movingUntil { catchUpFrames = 4 }   // waking from a hold: ease in, don't hop
            anchor = target
            movingUntil = now + ViewportView.settleTime
        }
        let following = now < movingUntil
        if following || shown == nil {
            if catchUpFrames > 0, let s = shown {
                shown = simd_slerp(s, target, 0.5)
                catchUpFrames -= 1
            } else {
                shown = target
            }
        }

        // Crossfade between map modes instead of switching.
        let k = CGFloat(1 - exp(-min(max(now - lastTick, 0), 0.1) * 11))
        lastTick = now
        func ease(_ v: CGFloat, to target: CGFloat) -> CGFloat {
            let n = v + (target - v) * k
            return abs(target - n) < 0.004 ? target : n
        }
        let mapMode = model.shownMapMode
        mapFill = ease(mapFill, to: mapMode == .full ? 1 : 0)
        mapLines = ease(mapLines, to: mapMode == .none || mapMode == .night ? 0 : 1)

        // The guessing game scores the direction through the centre of the screen as drawn.
        let rotation = simd_float3x3(shown ?? target)
        model.noteAim(rotation.transpose * SIMD3<Float>(0, 0, -1), at: now)

        let state = DrawnState(mapMode: mapMode, geometryVersion: model.geometryVersion, cutoffCount: model.cutoffCount,
                               selected: model.selected, focused: model.focused, size: bounds.size, focal: focal,
                               mapFill: mapFill, mapLines: mapLines, guess: model.guess,
                               aimBelowHorizon: model.aimBelowHorizon, skyVersion: model.skyVersion)
        guard following || state != lastDrawn || overlay.isAnimating else { return }
        lastDrawn = state
        PerfMonitor.shared.redraws += 1

        let cam = ViewCamera(enuToDevice: rotation, size: bounds.size, focal: focal)
        globe.camera = cam
        globe.fill = mapFill
        globe.lines = mapLines
        overlay.mapLabelAmount = mapFill
        globe.setGlobe(model.globe, frame: model.localFrame, version: model.geometryVersion)
        // During a round the screen is bare but for the crosshair, stars included.
        globe.setStars(model.stars, toLocal: model.hidesSky ? nil : model.starsToLocal)
        globe.render()

        overlay.camera = cam
        overlay.update()
    }

    private static func angle(_ a: simd_quatf, _ b: simd_quatf) -> Float {
        2 * acos(min(1, abs(simd_dot(a.vector, b.vector))))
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
        if model.guess != nil {
            // The menu closes on a tap outside it; during a round there is nothing on screen to pick.
            if model.guess == .choosing { withAnimation(.ui) { model.toggleGuessMenu() } }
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
