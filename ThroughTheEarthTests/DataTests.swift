import CoreGraphics
import XCTest
import simd
@testable import ThroughTheEarth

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
