import Foundation
import simd

/// The stars to magnitude 5, the constellation figures and their names, from d3-celestial.
/// Every position is a unit vector against the stars: the equator and equinox of 2000.
struct StarData: Sendable {
    struct Label: Sendable {
        var name: String
        var unit: SIMD3<Float>
        var isStar: Bool
    }
    /// Stars drawn alike: one brightness band and one colour.
    struct Group: Sendable {
        var stars: Range<Int>
        var radius: Float
        var alpha: Float
        /// 0 blue-white, 1 white, 2 yellow, 3 orange.
        var tint: Int
    }

    /// Sorted so that each group's stars are next to each other.
    var stars: [SIMD3<Float>] = []
    var groups: [Group] = []
    var lines: [[SIMD3<Float>]] = []
    /// Named stars first, brightest first, then the constellations.
    var labels: [Label] = []

    static func load() -> StarData {
        guard let url = Bundle.main.url(forResource: "sky", withExtension: "json", subdirectory: "Data")
                ?? Bundle.main.url(forResource: "sky", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return StarData() }

        func unit(_ ra: Double, _ dec: Double) -> SIMD3<Float> { SIMD3<Float>(unitVector(lat: dec, lon: ra)) }
        func number(_ any: Any) -> Double { (any as? NSNumber)?.doubleValue ?? 0 }

        var s = StarData()
        // Band the stars by brightness (a magnitude is a factor of 2.5) and by colour (B−V).
        var banded: [(band: Int, tint: Int, unit: SIMD3<Float>)] = []
        for row in obj["stars"] as? [[Any]] ?? [] where row.count >= 4 {
            let magnitude = number(row[2]), colour = number(row[3])
            let band = magnitude < 0.5 ? 0 : magnitude < 1.5 ? 1 : magnitude < 2.5 ? 2 : magnitude < 3.5 ? 3 : magnitude < 4.3 ? 4 : 5
            let tint = colour < 0.1 ? 0 : colour < 0.6 ? 1 : colour < 1.1 ? 2 : 3
            banded.append((band, tint, unit(number(row[0]), number(row[1]))))
        }
        banded.sort { ($0.band, $0.tint) < ($1.band, $1.tint) }
        s.stars = banded.map(\.unit)
        let radii: [Float] = [3.1, 2.5, 2.0, 1.5, 1.15, 0.9], alphas: [Float] = [1, 1, 0.95, 0.85, 0.7, 0.55]
        var start = 0
        while start < banded.count {
            var end = start
            while end < banded.count, banded[end].band == banded[start].band, banded[end].tint == banded[start].tint { end += 1 }
            s.groups.append(Group(stars: start..<end, radius: radii[banded[start].band], alpha: alphas[banded[start].band],
                                  tint: banded[start].tint))
            start = end
        }

        for line in obj["lines"] as? [[[Any]]] ?? [] {
            s.lines.append(line.compactMap { $0.count >= 2 ? unit(number($0[0]), number($0[1])) : nil })
        }
        for (key, isStar) in [("names", true), ("constellations", false)] {
            for row in obj[key] as? [[Any]] ?? [] where row.count >= 3 {
                guard let name = row[0] as? String else { continue }
                s.labels.append(Label(name: name, unit: unit(number(row[1]), number(row[2])), isStar: isStar))
            }
        }
        return s
    }
}
