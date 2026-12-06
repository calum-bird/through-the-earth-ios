import XCTest
import simd
@testable import ThroughTheEarth

final class GuessGameTests: XCTestCase {
    /// Largest first, as the bundled data is.
    private let data = CityData(names: ["Huge", "Big", "Near", "Mid", "Small", "Tiny"],
                                lat: [0, 10, 0.5, -20, 40, 60], lon: [100, -50, 0.5, 30, 170, -120],
                                population: [9_000_000, 6_000_000, 5_500_000, 2_000_000, 400_000, 50_000],
                                country: Array(repeating: "XX", count: 6), admin1: Array(repeating: "", count: 6))

    private func distances(from frame: LocalFrame) -> [Float] {
        AppModel.geometry(frame: frame, unit: data.unit).2
    }

    func testTargetsComeFromTheDifficultyBandAndAreNotNearby() {
        let km = distances(from: LocalFrame(lat: 0, lon: 0))
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<50 {
            let easy = GuessGame.pickTarget(data: data, distanceKm: km, difficulty: .easy, excluding: [], using: &rng)
            XCTAssertTrue(easy == 0 || easy == 1)   // "Near" is over 5M but under 500 km away
            XCTAssertEqual(GuessGame.pickTarget(data: data, distanceKm: km, difficulty: .medium, excluding: [], using: &rng), 3)
            XCTAssertEqual(GuessGame.pickTarget(data: data, distanceKm: km, difficulty: .hard, excluding: [], using: &rng), 4)
        }
    }

    func testTargetsDoNotRepeatUntilTheBandRunsOut() {
        let km = distances(from: LocalFrame(lat: 0, lon: 0))
        var rng = SystemRandomNumberGenerator()
        XCTAssertEqual(GuessGame.pickTarget(data: data, distanceKm: km, difficulty: .easy, excluding: [0], using: &rng), 1)
        XCTAssertNotNil(GuessGame.pickTarget(data: data, distanceKm: km, difficulty: .easy, excluding: [0, 1], using: &rng))
    }

    func testPointingStraightAtTheTargetScoresZero() {
        let frame = LocalFrame(lat: 0, lon: 0)
        let aim = SIMD3<Float>(simd_normalize(frame.direction(to: SIMD3<Double>(data.unit[3]))))
        let point = GuessGame.exitPoint(frame: frame, aim: aim)
        XCTAssertNotNil(point)
        let result = GuessGame.result(target: 3, point: point ?? .zero, data: data)
        XCTAssertEqual(result.missKm, 0, accuracy: 5)
        XCTAssertEqual(result.nearest, 3)
    }

    func testScoreIsTheDistanceFromWhereYouPointed() {
        let frame = LocalFrame(lat: 0, lon: 0)
        let aim = SIMD3<Float>(simd_normalize(frame.direction(to: SIMD3<Double>(data.unit[1]))))
        let result = GuessGame.result(target: 0, point: GuessGame.exitPoint(frame: frame, aim: aim) ?? .zero, data: data)
        XCTAssertEqual(result.missKm, Geo.surfaceKm(lat1: 0, lon1: 100, lat2: 10, lon2: -50), accuracy: 5)
        XCTAssertEqual(result.nearest, 1)
    }

    func testHarderLevelsGiveAwayLessAboutWhereTheCityIs() {
        XCTAssertEqual(Difficulty.allCases.filter(\.namesCountry), [.tutorial, .easy])
        XCTAssertEqual(Difficulty.allCases.filter(\.namesRegion), [.tutorial, .easy, .medium])
    }

    func testPointsFallWithTheLogarithmOfTheMiss() {
        XCTAssertEqual(GuessGame.points(missKm: 0), 100)
        XCTAssertEqual(GuessGame.points(missKm: 250), 100)
        XCTAssertEqual(GuessGame.points(missKm: 500), 77)
        XCTAssertEqual(GuessGame.points(missKm: 1_000), 54)
        XCTAssertEqual(GuessGame.points(missKm: 5_000), 0)
        XCTAssertEqual(GuessGame.points(missKm: 20_000), 0)
        // Halving the miss is worth the same anywhere on the scale.
        XCTAssertEqual(GuessGame.points(missKm: 400) - GuessGame.points(missKm: 800),
                       GuessGame.points(missKm: 1_600) - GuessGame.points(missKm: 3_200), accuracy: 1)
    }

    func testAimIsTakenFromBeforeTheTap() {
        var trace = AimTrace()
        trace.add(SIMD3(0, 1, -1), at: 10.0)
        trace.add(SIMD3(0, 1, -2), at: 10.5)
        trace.add(SIMD3(0, 1, -3), at: 10.9)   // the nudge
        XCTAssertEqual(trace.aim(before: 11.0)?.z, -2)
        XCTAssertEqual(trace.latest?.z, -3)
        XCTAssertEqual(trace.aim(before: 10.1)?.z, -1)  // nothing old enough: the oldest
    }
}
