import Foundation
import simd

/// Natural Earth 1:110m land, lakes, borders and country label points, as unit vectors.
struct GlobeData: Sendable {
    struct Ring: Sendable {
        var points: [SIMD3<Double>]
        var lonLat: [SIMD2<Double>]
    }
    struct Label: Sendable {
        var name: String
        var unit: SIMD3<Double>
        var rank: Int
        var kind: Kind
        enum Kind: Sendable { case country, ocean, pole }
    }

    var land: [Ring] = []
    var lakes: [Ring] = []
    var borders: [[SIMD3<Double>]] = []
    var labels: [Label] = []

    static func load() -> GlobeData {
        guard let url = Bundle.main.url(forResource: "globe", withExtension: "json", subdirectory: "Data")
                ?? Bundle.main.url(forResource: "globe", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return GlobeData() }

        func ring(_ any: Any) -> Ring? {
            guard let pts = any as? [[Double]], pts.count >= 3 else { return nil }
            let ll = pts.map { SIMD2($0[0], $0[1]) }
            return Ring(points: ll.map { unitVector(lat: $0.y, lon: $0.x) }, lonLat: ll)
        }
        var g = GlobeData()
        g.land = (obj["land"] as? [Any] ?? []).compactMap(ring)
        g.lakes = (obj["lakes"] as? [Any] ?? []).compactMap(ring)
        g.borders = (obj["borders"] as? [[[Double]]] ?? []).map { $0.map { unitVector(lat: $0[1], lon: $0[0]) } }
        for item in obj["labels"] as? [[Any]] ?? [] {
            guard item.count >= 3, let name = item[0] as? String,
                  let lon = (item[1] as? NSNumber)?.doubleValue, let lat = (item[2] as? NSNumber)?.doubleValue else { continue }
            let rank = (item.count > 3 ? (item[3] as? NSNumber)?.intValue : nil) ?? 5
            g.labels.append(Label(name: name, unit: unitVector(lat: lat, lon: lon), rank: rank, kind: .country))
        }
        let oceans: [(String, Double, Double)] = [
            ("Pacific Ocean", 5, -150), ("Pacific Ocean", -30, -120), ("Pacific Ocean", 30, 165),
            ("Atlantic Ocean", 28, -42), ("Atlantic Ocean", -22, -15),
            ("Indian Ocean", -22, 78), ("Arctic Ocean", 80, -150), ("Southern Ocean", -62, 40),
            ("Southern Ocean", -62, -120),
        ]
        for (name, lat, lon) in oceans {
            g.labels.append(Label(name: name, unit: unitVector(lat: lat, lon: lon), rank: 0, kind: .ocean))
        }
        g.labels.append(Label(name: "North Pole", unit: SIMD3(0, 0, 1), rank: 0, kind: .pole))
        g.labels.append(Label(name: "South Pole", unit: SIMD3(0, 0, -1), rank: 0, kind: .pole))
        g.labels.sort { ($0.kind == .country ? 1 : 0, $0.rank) < ($1.kind == .country ? 1 : 0, $1.rank) }
        return g
    }
}

/// Ray-casting point-in-polygon on longitude/latitude, good enough to find the land the viewer stands on.
func ringContains(_ ring: [SIMD2<Double>], lon: Double, lat: Double) -> Bool {
    var inside = false
    var j = ring.count - 1
    for i in 0..<ring.count {
        let a = ring[i], b = ring[j]
        if (a.y > lat) != (b.y > lat) {
            let x = a.x + (lat - a.y) / (b.y - a.y) * (b.x - a.x)
            if lon < x { inside.toggle() }
        }
        j = i
    }
    return inside
}
