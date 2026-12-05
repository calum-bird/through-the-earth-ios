import CoreGraphics
import XCTest
import simd
@testable import ThroughTheEarth

final class GeometryTests: XCTestCase {
    func testQuarterWayRoundIs45DegreesDown() {
        let frame = LocalFrame(lat: 0, lon: 0)
        let d = frame.direction(lat: 0, lon: 90)  // due east, a quarter of the way round
        let elevation = atan2(d.z, hypot(d.x, d.y)) * 180 / .pi
        XCTAssertEqual(elevation, -45, accuracy: 1e-9)
        XCTAssertGreaterThan(d.x, 0)  // east
    }

    func testAntipodeIsStraightDown() {
        let frame = LocalFrame(lat: 48.42, lon: -123.37)
        let d = simd_normalize(frame.direction(lat: -48.42, lon: 56.63))
        XCTAssertEqual(d.z, -1, accuracy: 1e-9)
    }

    func testNorthIsNorth() {
        let frame = LocalFrame(lat: 10, lon: 20)
        let d = frame.direction(lat: 30, lon: 20)
        XCTAssertGreaterThan(d.y, 0)
        XCTAssertEqual(d.x, 0, accuracy: 1e-12)
    }

    func testDistances() {
        let km = Geo.surfaceKm(lat1: 48.86, lon1: 2.35, lat2: 51.51, lon2: -0.13)  // Paris to London
        XCTAssertEqual(km, 343, accuracy: 5)
        XCTAssertEqual(Geo.chordKm(theta: .pi), 2 * Earth.radiusKm, accuracy: 1e-9)
    }
}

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

final class DataTests: XCTestCase {
    func testParse() {
        let tsv = "Shanghai\t31.22\t121.46\t24874500\tCN\t23\nZürich\t47.37\t8.55\t341730\tCH\tZH\n"
        let d = CityData.parse(Data(tsv.utf8))
        XCTAssertEqual(d.count, 2)
        XCTAssertEqual(d.names[1], "Zürich")
        XCTAssertEqual(d.lon[0], 121.46, accuracy: 1e-4)
        XCTAssertEqual(d.population[0], 24_874_500)
        XCTAssertEqual(d.admin1[1], "ZH")
        XCTAssertEqual(d.prefixCount(atLeast: 1_000_000), 1)
    }

    func testBundledDataIsSortedAndTopIsAPrefix() throws {
        let top = try XCTUnwrap(CityData.load(resource: "top"))
        let all = try XCTUnwrap(CityData.load(resource: "cities"))
        XCTAssertEqual(top.count, 5_871)
        XCTAssertEqual(all.count, 226_664)
        for i in stride(from: 0, to: top.count, by: 97) { XCTAssertEqual(top.names[i], all.names[i]) }
        XCTAssertTrue(zip(all.population, all.population.dropFirst()).allSatisfy { $0 >= $1 })
        XCTAssertEqual(all.prefixCount(atLeast: 1_000), 139_656)
    }

    func testSearch() throws {
        let all = try XCTUnwrap(CityData.load(resource: "cities"))
        let s = CitySearch(data: all, regions: Regions.load())
        let paris = s.search("paris")
        XCTAssertEqual(all.country[paris[0]], "FR")
        let parisUS = s.search("Paris, US")
        XCTAssertFalse(parisUS.isEmpty)
        XCTAssertTrue(parisUS.allSatisfy { all.country[$0] == "US" })
        let springfield = s.search("Springfield, IL")
        XCTAssertEqual(all.admin1[springfield[0]], "IL")
        let sao = s.search("sao paulo")
        XCTAssertEqual(all.names[sao[0]], "São Paulo")
        XCTAssertLessThanOrEqual(s.search("san").count, 25)
    }

    @MainActor func testSliderSnapsToTwoSignificantFigures() {
        XCTAssertEqual(AppModel.population(atSlider: 0), 10_000_000)
        XCTAssertEqual(AppModel.population(atSlider: 0.25), 1_000_000)
        XCTAssertEqual(AppModel.population(atSlider: 1), 1_000)
        XCTAssertEqual(AppModel.roundTwoSignificant(1_234_567), 1_200_000)
        XCTAssertEqual(SettingsPanel.readout(1_000_000), "1.0M")
        XCTAssertEqual(SettingsPanel.readout(250_000), "250k")
    }

    func testFlag() {
        XCTAssertEqual(flagEmoji("TR"), "🇹🇷")
    }
}
