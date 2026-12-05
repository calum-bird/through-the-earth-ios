import CoreGraphics
import simd

/// A pinhole camera looking out of the back of the phone.
///
/// Directions are given in the viewer's east/north/up frame and rotated into the phone's frame:
/// x to the right of the screen, y towards the top of the screen, z out of the screen towards the user.
/// The back camera therefore looks along -z.
struct ViewCamera {
    /// Rows are the phone's x, y and z axes expressed in east/north/up.
    var enuToDevice: simd_float3x3
    var size: CGSize
    /// Focal length in points.
    var focal: Float

    var cx: Float { Float(size.width) / 2 }
    var cy: Float { Float(size.height) / 2 }

    @inline(__always)
    func toDevice(_ enu: SIMD3<Float>) -> SIMD3<Float> { enuToDevice * enu }

    /// Screen position of a device-frame direction, or nil when it is behind the camera.
    @inline(__always)
    func project(device d: SIMD3<Float>) -> CGPoint? {
        guard d.z < -1e-6 else { return nil }
        let s = focal / -d.z
        return CGPoint(x: CGFloat(cx + d.x * s), y: CGFloat(cy - d.y * s))
    }

    @inline(__always)
    func project(enu: SIMD3<Float>) -> CGPoint? { project(device: toDevice(enu)) }

    /// Screen position for a direction that has already passed `frustumPlanes` clipping.
    @inline(__always)
    func projectClipped(device d: SIMD3<Float>) -> CGPoint {
        let s = focal / max(-d.z, 1e-6)
        return CGPoint(x: CGFloat(cx + d.x * s), y: CGFloat(cy - d.y * s))
    }

    /// Up (towards the zenith) in the phone's frame.
    var upInDevice: SIMD3<Float> { enuToDevice.columns.2 }

    /// The four side planes of the view pyramid as inward-pointing normals through the eye,
    /// widened by `margin` points. Their intersection is the visible pyramid in front of the camera.
    func frustumPlanes(margin: Float = 4) -> [SIMD3<Float>] {
        let a = (cx + margin) / focal                     // left
        let b = (Float(size.width) - cx + margin) / focal // right
        let c = (Float(size.height) - cy + margin) / focal // bottom
        let d = (cy + margin) / focal                     // top
        return [SIMD3(1, 0, -a), SIMD3(-1, 0, -b), SIMD3(0, 1, -c), SIMD3(0, -1, -d)]
    }

    /// Device-frame directions through the four screen corners (clockwise from top left).
    func cornerRays(margin: Float = 4) -> [SIMD3<Float>] {
        let l = -(cx + margin) / focal, r = (Float(size.width) - cx + margin) / focal
        let t = (cy + margin) / focal, btm = -(Float(size.height) - cy + margin) / focal
        return [SIMD3(l, t, -1), SIMD3(r, t, -1), SIMD3(r, btm, -1), SIMD3(l, btm, -1)]
    }

    /// Build a camera from yaw (bearing of the view, radians clockwise from north) and pitch (radians, up positive).
    static func lookMatrix(yaw: Double, pitch: Double) -> simd_float3x3 {
        let f = SIMD3<Double>(sin(yaw) * cos(pitch), cos(yaw) * cos(pitch), sin(pitch))
        let right = simd_normalize(SIMD3<Double>(cos(yaw), -sin(yaw), 0))
        let up = simd_cross(right, f)
        return simd_float3x3(rows: [SIMD3<Float>(right), SIMD3<Float>(up), SIMD3<Float>(-f)])
    }

    /// Focal length in points for a camera whose image is `imageSize` pixels (portrait), with field of view
    /// `fovDegrees` along the image's long side, shown aspect-fill in `viewSize`.
    static func focalLength(viewSize: CGSize, imageSize: CGSize, fovDegrees: Double) -> Float {
        let longSide = max(imageSize.width, imageSize.height)
        let fImage = (longSide / 2) / tan(fovDegrees * .pi / 360)
        let scale = max(viewSize.width / imageSize.width, viewSize.height / imageSize.height)
        return Float(fImage * scale)
    }
}

// MARK: - Clipping in 3D

enum Clip {
    /// Sutherland–Hodgman clip of a closed ring of directions against planes through the origin.
    /// The ring must lie in an open half-space (a proper cone) for the result to be meaningful.
    static func polygon(_ ring: [SIMD3<Float>], planes: [SIMD3<Float>]) -> [SIMD3<Float>] {
        var out = ring
        for n in planes {
            guard !out.isEmpty else { return out }
            let input = out
            out.removeAll(keepingCapacity: true)
            var s = input[input.count - 1]
            var ds = simd_dot(n, s)
            for e in input {
                let de = simd_dot(n, e)
                if de >= 0 {
                    if ds < 0 { out.append(s + (e - s) * (ds / (ds - de))) }
                    out.append(e)
                } else if ds >= 0 {
                    out.append(s + (e - s) * (ds / (ds - de)))
                }
                s = e
                ds = de
            }
        }
        return out
    }

    /// Clip a segment against planes through the origin. Returns the visible part, if any.
    @inline(__always)
    static func segment(_ a: SIMD3<Float>, _ b: SIMD3<Float>, planes: [SIMD3<Float>]) -> (SIMD3<Float>, SIMD3<Float>, Bool, Bool)? {
        var t0: Float = 0, t1: Float = 1
        for n in planes {
            let da = simd_dot(n, a), db = simd_dot(n, b)
            if da < 0 && db < 0 { return nil }
            if da < 0 { t0 = max(t0, da / (da - db)) }
            else if db < 0 { t1 = min(t1, da / (da - db)) }
            if t0 > t1 { return nil }
        }
        let d = b - a
        return (a + d * t0, a + d * t1, t0 > 0, t1 < 1)
    }
}
