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
