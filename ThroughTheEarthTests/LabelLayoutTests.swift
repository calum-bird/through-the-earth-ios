import CoreGraphics
import XCTest
import simd
@testable import ThroughTheEarth

final class LabelLayoutTests: XCTestCase {
    /// Places cities at given screen points by inverting the projection of a camera looking north.
    func run(points: [CGPoint], width: CGFloat = 60) -> [PlacedLabel] {
        let size = CGSize(width: 400, height: 800)
        let cam = ViewCamera(enuToDevice: ViewCamera.lookMatrix(yaw: 0, pitch: 0), size: size, focal: 500)
        let dirs = points.map { p in SIMD3<Float>(Float(p.x - 200) / 500, 1, -Float(p.y - 400) / 500) }
        let far = [Float](repeating: 0.5, count: dirs.count)
        var layout = LabelLayout()
        dirs.withUnsafeBufferPointer { d in
            far.withUnsafeBufferPointer { f in
                layout.run(camera: cam, directions: d, far: f, count: dirs.count) { _, _ in width }
            }
        }
        return layout.placed
    }

    func testNeighbourWithin26ptIsAbsorbedWithoutAMark() {
        let placed = run(points: [CGPoint(x: 100, y: 100), CGPoint(x: 120, y: 120)])
        XCTAssertEqual(placed.map(\.index), [0])
    }

    func testOverlappingBoxIsDropped() {
        // 30 pt across: outside the merge distance, but the label boxes overlap.
        let placed = run(points: [CGPoint(x: 100, y: 100), CGPoint(x: 130, y: 100)])
        XCTAssertEqual(placed.map(\.index), [0])
    }

    func testSeparateCitiesBothDrawn() {
        let placed = run(points: [CGPoint(x: 100, y: 100), CGPoint(x: 100, y: 200)])
        XCTAssertEqual(placed.map(\.index), [0, 1])
    }

    func testFarOffScreenIsSkipped() {
        let placed = run(points: [CGPoint(x: 100, y: -60), CGPoint(x: -30, y: 300)])
        XCTAssertEqual(placed.map(\.index), [1])
    }

    /// A label that is already showing keeps its place when a neighbour drifts close;
    /// the same arrangement seen fresh would not show it.
    func testShownLabelHoldsItsPlace() {
        let size = CGSize(width: 400, height: 800)
        let cam = ViewCamera(enuToDevice: ViewCamera.lookMatrix(yaw: 0, pitch: 0), size: size, focal: 500)
        func frame(_ layout: inout LabelLayout, gap: CGFloat) -> [Int] {
            let pts = [CGPoint(x: 100, y: 100), CGPoint(x: 100, y: 100 + gap)]
            let dirs = pts.map { p in SIMD3<Float>(Float(p.x - 200) / 500, 1, -Float(p.y - 400) / 500) }
            let far: [Float] = [0.5, 0.5]
            dirs.withUnsafeBufferPointer { d in far.withUnsafeBufferPointer { f in
                layout.run(camera: cam, directions: d, far: f, count: 2) { _, _ in 60 }
            } }
            return layout.placed.map(\.index)
        }
        var moving = LabelLayout()
        XCTAssertEqual(frame(&moving, gap: 60), [0, 1])
        XCTAssertEqual(frame(&moving, gap: 32), [0, 1])
        XCTAssertEqual(frame(&moving, gap: 15), [0])
        XCTAssertEqual(frame(&moving, gap: 32), [0])  // and it does not blink straight back
        var fresh = LabelLayout()
        XCTAssertEqual(frame(&fresh, gap: 32), [0])
    }

    func testHitFindsTheLabel() {
        var layout = LabelLayout()
        let size = CGSize(width: 400, height: 800)
        let cam = ViewCamera(enuToDevice: ViewCamera.lookMatrix(yaw: 0, pitch: 0), size: size, focal: 500)
        let dirs: [SIMD3<Float>] = [SIMD3(0, 1, 0)]
        let far: [Float] = [0]
        dirs.withUnsafeBufferPointer { d in far.withUnsafeBufferPointer { f in
            layout.run(camera: cam, directions: d, far: f, count: 1) { _, _ in 50 }
        } }
        XCTAssertEqual(layout.hit(CGPoint(x: 230, y: 400)), 0)
        XCTAssertNil(layout.hit(CGPoint(x: 30, y: 30)))
    }
}
