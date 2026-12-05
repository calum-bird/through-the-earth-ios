import CoreGraphics
import XCTest
import simd
@testable import ThroughTheEarth

final class CameraTests: XCTestCase {
    let size = CGSize(width: 390, height: 844)

    func camera(yaw: Double, pitch: Double) -> ViewCamera {
        ViewCamera(enuToDevice: ViewCamera.lookMatrix(yaw: yaw, pitch: pitch), size: size,
                   focal: ViewCamera.focalLength(viewSize: size, imageSize: CGSize(width: 3024, height: 4032), fovDegrees: 67))
    }

    func testLookingAtSomethingPutsItInTheMiddle() {
        let cam = camera(yaw: 0.7, pitch: -0.3)
        let dir = SIMD3<Float>(Float(sin(0.7) * cos(-0.3)), Float(cos(0.7) * cos(-0.3)), Float(sin(-0.3)))
        let p = cam.project(enu: dir)!
        XCTAssertEqual(p.x, size.width / 2, accuracy: 0.01)
        XCTAssertEqual(p.y, size.height / 2, accuracy: 0.01)
    }

    func testEastIsRightWhenFacingNorth() {
        let cam = camera(yaw: 0, pitch: 0)
        let p = cam.project(enu: SIMD3(0.2, 1, 0))!
        XCTAssertGreaterThan(p.x, size.width / 2)
        let below = cam.project(enu: SIMD3(0, 1, -0.2))!
        XCTAssertGreaterThan(below.y, size.height / 2)
        XCTAssertNil(cam.project(enu: SIMD3(0, -1, 0)))  // behind
    }

    func testAspectFillUsesTheLongSide() {
        // A 4:3 image filling a tall screen is fitted by height; 67° then spans the screen height.
        let f = ViewCamera.focalLength(viewSize: size, imageSize: CGSize(width: 3, height: 4), fovDegrees: 67)
        let halfHeightAngle = atan(Double(size.height) / 2 / Double(f)) * 360 / .pi
        XCTAssertEqual(halfHeightAngle, 67, accuracy: 0.01)
    }

    func testCapAroundNadirCoversTheWholeViewWhenLookingDown() {
        let cam = camera(yaw: 0, pitch: -.pi / 2 + 0.01)
        let ring = (0..<64).map { k in
            cam.toDevice(SIMD3<Float>(Geo.direction(bearing: Double(k) / 64 * 2 * .pi, depression: 0.3)))
        }
        let clipped = Clip.polygon(ring, planes: cam.frustumPlanes(margin: 0)).map(cam.projectClipped)
        let xs = clipped.map(\.x), ys = clipped.map(\.y)
        XCTAssertEqual(xs.min()!, 0, accuracy: 0.5)
        XCTAssertEqual(xs.max()!, size.width, accuracy: 0.5)
        XCTAssertEqual(ys.min()!, 0, accuracy: 0.5)
        XCTAssertEqual(ys.max()!, size.height, accuracy: 0.5)
    }

    func testSegmentClipping() {
        let planes = camera(yaw: 0, pitch: 0).frustumPlanes(margin: 0)
        let cam = camera(yaw: 0, pitch: 0)
        // From straight ahead to straight behind: the visible part starts ahead and stops at the frustum.
        let a = cam.toDevice(SIMD3(0, 1, 0)), b = cam.toDevice(SIMD3(1, -1, 0))
        let r = Clip.segment(a, b, planes: planes)
        XCTAssertNotNil(r)
        XCTAssertFalse(r!.2)
        XCTAssertTrue(r!.3)
        XCTAssertNil(Clip.segment(cam.toDevice(SIMD3(0, -1, 0)), cam.toDevice(SIMD3(0.1, -1, 0)), planes: planes))
    }
}
