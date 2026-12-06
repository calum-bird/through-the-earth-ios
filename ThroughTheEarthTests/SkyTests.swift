import XCTest
import simd
@testable import ThroughTheEarth

final class SkyTests: XCTestCase {
    private func date(_ s: String) -> Date {
        let f = ISO8601DateFormatter()
        return f.date(from: s + ":00Z")!
    }

    /// Azimuth and elevation from JPL Horizons (airless, apparent) for 33° S, 70° W.
    func testDirectionsMatchHorizons() {
        let frame = LocalFrame(lat: -33, lon: -70)
        let cases: [(String, SkyBody, Double, Double)] = [
            ("2026-12-06T12:00", .sun, 98.696450, 30.125499),
            ("2026-12-06T12:00", .moon, 80.018183, 54.888456),
            ("2026-12-06T12:00", .mercury, 87.551148, 41.067513),
            ("2026-12-06T12:00", .venus, 50.324047, 57.644763),
            ("2026-12-06T12:00", .mars, 324.147339, 37.047002),
            ("2026-12-06T12:00", .jupiter, 317.544031, 32.437674),
            ("2026-12-06T12:00", .saturn, 185.657606, -57.671806),
            ("2026-12-06T12:00", .uranus, 270.774122, -39.170778),
            ("2026-12-06T12:00", .neptune, 174.156701, -56.227461),
            ("2031-06-21T03:30", .sun, 243.322252, -71.572159),
            ("2031-06-21T03:30", .moon, 252.051373, -58.825274),
            ("2031-06-21T03:30", .mars, 287.856497, 49.598788),
            ("2031-06-21T03:30", .jupiter, 46.868384, 75.838848),
            ("2019-01-21T05:12", .moon, 353.974718, 35.606724),
            ("2019-01-21T05:12", .venus, 126.921793, -16.050983),
            ("2019-01-21T05:12", .saturn, 154.774161, -30.390150),
        ]
        for (when, body, azimuth, elevation) in cases {
            let d = Sky.direction(of: body, at: date(when), frame: frame)
            let expected = Geo.direction(bearing: azimuth * .pi / 180, depression: -elevation * .pi / 180)
            let off = centralAngle(d, expected) * 180 / .pi
            XCTAssertLessThan(off, 0.15, "\(body.name) at \(when) is \(off)° out")
        }
    }

    /// A planet's direction worked out the way a star's is (from its place against the stars, through the
    /// one matrix) must agree with the direction that was checked against Horizons.
    func testStarsTurnWithTheSameSkyAsThePlanets() {
        let frame = LocalFrame(lat: 49, lon: -123)
        for when in ["2019-01-21T05:12", "2026-12-06T12:00", "2040-08-15T22:40"] {
            let turn = Sky.starsToLocal(at: date(when), frame: frame)
            for body in [SkyBody.sun, .venus, .jupiter, .neptune] {
                let asStar = turn * Sky.catalogueDirection(of: body, at: date(when))
                let off = centralAngle(asStar, Sky.direction(of: body, at: date(when), frame: frame)) * 180 / .pi
                XCTAssertLessThan(off, 0.01, "\(body.name) at \(when) is \(off)° out")
            }
        }
    }

    func testOnlyTheSunShowsByDayUntilTheUserChooses() {
        for layer in SkyLayer.allCases {
            XCTAssertEqual(layer.isShown(choice: nil, night: false), layer == .sun)
            XCTAssertTrue(layer.isShown(choice: nil, night: true))
            // A choice stands whatever the hour.
            for night in [false, true] {
                XCTAssertTrue(layer.isShown(choice: true, night: night))
                XCTAssertFalse(layer.isShown(choice: false, night: night))
            }
        }
    }

    func testNightIsFromSunsetToSunrise() {
        // Greenwich, 21 June 2026: the Sun sets at 20:21 UTC and rises at 03:43.
        let frame = LocalFrame(lat: 51.4779, lon: 0)
        func night(_ when: String) -> Bool { Sky.isNight(sun: Sky.direction(of: .sun, at: date(when), frame: frame)) }
        XCTAssertFalse(night("2026-06-21T20:15"))
        XCTAssertTrue(night("2026-06-21T20:27"))
        XCTAssertTrue(night("2026-06-21T03:37"))
        XCTAssertFalse(night("2026-06-21T03:49"))
    }

    func testBundledStarsLoad() {
        let stars = StarData.load()
        XCTAssertEqual(stars.stars.count, 1_627)
        XCTAssertEqual(stars.groups.reduce(0) { $0 + $1.stars.count }, stars.stars.count)
        XCTAssertEqual(stars.labels.filter { !$0.isStar }.count, 89)
        XCTAssertEqual(stars.labels.first?.name, "Sirius")
        // Sirius: right ascension 101.29°, declination −16.72°.
        let sirius = SIMD3<Float>(unitVector(lat: -16.716, lon: 101.287))
        XCTAssertTrue(stars.stars.contains { simd_distance($0, sirius) < 1e-4 })
        XCTAssertTrue(stars.lines.allSatisfy { $0.count >= 2 })
    }

    func testTheMoonIsFullDuringALunarEclipseAndDarkDuringASolarOne() {
        // Mid-eclipse of the total lunar eclipse of 21 January 2019, and of the total solar eclipse of 8 April 2024.
        XCTAssertGreaterThan(Sky.moonLitFraction(at: date("2019-01-21T05:12")), 0.999)
        XCTAssertLessThan(Sky.moonLitFraction(at: date("2024-04-08T18:17")), 0.001)
    }

    func testTheSunIsOverheadAtNoonOnTheEquatorAtAnEquinox() {
        // 20 March 2026, 14:46 UTC: the Sun crosses the equator. Local noon there is near 42° W.
        let when = date("2026-03-20T14:46")
        let p = simd_normalize(Sky.position(of: .sun, at: when))
        XCTAssertEqual(asin(p.z) * 180 / .pi, 0, accuracy: 0.05)
        let frame = LocalFrame(lat: 0, lon: atan2(p.y, p.x) * 180 / .pi)
        XCTAssertGreaterThan(Sky.direction(of: .sun, at: when, frame: frame).z, 0.9999)
    }
}
