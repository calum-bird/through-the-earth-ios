import CoreMotion
import QuartzCore
import simd

/// Which way the phone points, as a rotation from east/north/up into the phone's frame.
///
/// Uses Core Motion device motion referenced to true north (fused gyro, accelerometer and compass).
/// Without motion hardware (the simulator) the view is steered by dragging instead.
final class OrientationSource {
    private let motion = CMMotionManager()
    private(set) var usesMotion = false
    private(set) var referenceFrame: CMAttitudeReferenceFrame = .xArbitraryZVertical

    /// Drag-to-look fallback. Yaw is the bearing of the view, pitch is up-positive.
    var yaw: Double = 0
    var pitch: Double = -22 * .pi / 180

    private var smoothed: simd_quatf?
    /// Votes on whether `rotationMatrix` maps reference to device (positive) or device to reference (negative),
    /// settled by comparing against measured gravity.
    private var conventionVotes = 0

    /// Measuring aid: `-perfSpin <degrees per second>` turns the view steadily about the vertical,
    /// so performance in motion can be measured with the phone lying on a desk.
    private let spinRate = UserDefaults.standard.double(forKey: "perfSpin") * .pi / 180
    private let spinStart = CACurrentMediaTime()

    /// Low-pass factor per 60 Hz frame, to remove hand tremor. Scaled by the real frame time,
    /// so the feel is the same at 30 fps.
    static let smoothing: Float = 0.3
    private var lastTime: CFTimeInterval = 0

    func start() {
        guard motion.isDeviceMotionAvailable else { usesMotion = false; return }
        let frames = CMMotionManager.availableAttitudeReferenceFrames()
        for f in [CMAttitudeReferenceFrame.xTrueNorthZVertical, .xMagneticNorthZVertical, .xArbitraryCorrectedZVertical]
        where frames.contains(f) {
            referenceFrame = f
            break
        }
        motion.deviceMotionUpdateInterval = 1.0 / 60
        motion.showsDeviceMovementDisplay = true
        motion.startDeviceMotionUpdates(using: referenceFrame)
        usesMotion = true
    }

    func stop() { motion.stopDeviceMotionUpdates() }

    /// Current rotation from east/north/up into the phone frame, smoothed.
    func current() -> simd_float3x3 {
        var target: simd_float3x3
        var fromSensors = false
        if usesMotion, let dm = motion.deviceMotion {
            target = OrientationSource.enuToDevice(dm, votes: &conventionVotes)
            fromSensors = true
        } else {
            target = ViewCamera.lookMatrix(yaw: yaw, pitch: pitch)
        }
        if spinRate != 0 {
            let turn = simd_quatf(angle: Float((CACurrentMediaTime() - spinStart) * spinRate), axis: SIMD3(0, 0, 1))
            target = target * simd_float3x3(turn)
        }
        let q = simd_quatf(target)
        guard fromSensors, let s = smoothed else { smoothed = q; return target }
        // Keep to the short way round.
        let qq = simd_dot(s.vector, q.vector) < 0 ? simd_quatf(vector: -q.vector) : q
        let now = CACurrentMediaTime()
        let frames = Float(min(max(now - lastTime, 1.0 / 120), 0.1) * 60)
        lastTime = now
        smoothed = simd_normalize(simd_slerp(s, qq, 1 - pow(1 - OrientationSource.smoothing, frames)))
        return simd_float3x3(smoothed!)
    }

    /// Reference frame axes are x = north, y = west, z = up.
    private static let enuToReference = simd_float3x3(rows: [SIMD3(0, 1, 0), SIMD3(-1, 0, 0), SIMD3(0, 0, 1)])

    private static func enuToDevice(_ dm: CMDeviceMotion, votes: inout Int) -> simd_float3x3 {
        let m = dm.attitude.rotationMatrix
        let r = simd_float3x3(rows: [
            SIMD3(Float(m.m11), Float(m.m12), Float(m.m13)),
            SIMD3(Float(m.m21), Float(m.m22), Float(m.m23)),
            SIMD3(Float(m.m31), Float(m.m32), Float(m.m33)),
        ])
        // Gravity in the reference frame is straight down. Whichever reading of the matrix predicts the
        // measured gravity is the right one; vote only when the two readings disagree clearly.
        let g = SIMD3<Float>(Float(dm.gravity.x), Float(dm.gravity.y), Float(dm.gravity.z))
        let down = SIMD3<Float>(0, 0, -1)
        let a = r * down, b = r.transpose * down
        if simd_distance(a, b) > 0.3 {
            if simd_distance(a, g) < simd_distance(b, g) { votes = min(votes + 1, 100) } else { votes = max(votes - 1, -100) }
        }
        let refToDevice = votes >= 0 ? r : r.transpose
        return refToDevice * enuToReference
    }
}
