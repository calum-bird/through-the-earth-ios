import Foundation
import simd

/// Every place, sorted by population, largest first, so "every city over N" is a prefix.
/// Rows match between `top.tsv` and `cities.tsv`, so an index means the same place in both.
final class CityData: @unchecked Sendable {
    let names: [String]
    let lat: [Float]
    let lon: [Float]
    let population: [Int32]
    let country: [String]
    let admin1: [String]
    /// Unit vectors from the Earth's centre.
    let unit: [SIMD3<Float>]

    var count: Int { names.count }

    init(names: [String], lat: [Float], lon: [Float], population: [Int32], country: [String], admin1: [String]) {
        self.names = names
        self.lat = lat
        self.lon = lon
        self.population = population
        self.country = country
        self.admin1 = admin1
        var unit = [SIMD3<Float>]()
        unit.reserveCapacity(names.count)
        for i in 0..<names.count {
            unit.append(SIMD3<Float>(unitVector(lat: Double(lat[i]), lon: Double(lon[i]))))
        }
        self.unit = unit
    }

    static let empty = CityData(names: [], lat: [], lon: [], population: [], country: [], admin1: [])

    /// Number of rows with population at or above `cutoff` (a prefix of the list).
    func prefixCount(atLeast cutoff: Int) -> Int {
        var lo = 0, hi = population.count
        let c = Int32(clamping: cutoff)
        while lo < hi {
            let mid = (lo + hi) / 2
            if population[mid] >= c { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    // MARK: Parsing

    /// Parse `name, lat, lon, population, country, admin1` rows.
    static func parse(_ data: Data) -> CityData {
        var names = [String](), lat = [Float](), lon = [Float](), pop = [Int32](), cc = [String](), a1 = [String]()
        let estimate = data.count / 34
        names.reserveCapacity(estimate); lat.reserveCapacity(estimate); lon.reserveCapacity(estimate)
        pop.reserveCapacity(estimate); cc.reserveCapacity(estimate); a1.reserveCapacity(estimate)

        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            let n = bytes.count
            var i = 0
            var fieldStart = [Int](repeating: 0, count: 7)
            while i < n {
                // One line: find the five tabs and the newline.
                var f = 0
                fieldStart[0] = i
                var j = i
                while j < n && bytes[j] != 10 {
                    if bytes[j] == 9 && f < 5 { f += 1; fieldStart[f] = j + 1 }
                    j += 1
                }
                fieldStart[6] = j + 1
                if f == 5 {
                    func str(_ k: Int) -> String {
                        let a = fieldStart[k], b = fieldStart[k + 1] - 1
                        return String(decoding: UnsafeBufferPointer(rebasing: bytes[a..<b]), as: UTF8.self)
                    }
                    func num(_ k: Int) -> Double {
                        let a = fieldStart[k], b = fieldStart[k + 1] - 1
                        var v = 0.0, sign = 1.0, frac = 0.0, scale = 1.0, seenDot = false
                        var p = a
                        if p < b && bytes[p] == 45 { sign = -1; p += 1 }
                        while p < b {
                            let ch = bytes[p]
                            if ch == 46 { seenDot = true }
                            else if ch >= 48 && ch <= 57 {
                                if seenDot { scale *= 10; frac = frac * 10 + Double(ch - 48) }
                                else { v = v * 10 + Double(ch - 48) }
                            }
                            p += 1
                        }
                        return sign * (v + frac / scale)
                    }
                    names.append(str(0))
                    lat.append(Float(num(1)))
                    lon.append(Float(num(2)))
                    pop.append(Int32(clamping: Int(num(3))))
                    cc.append(str(4))
                    a1.append(str(5))
                }
                i = j + 1
            }
        }
        return CityData(names: names, lat: lat, lon: lon, population: pop, country: cc, admin1: a1)
    }

    static func load(resource: String) -> CityData? {
        guard let url = Bundle.main.url(forResource: resource, withExtension: "tsv", subdirectory: "Data")
                ?? Bundle.main.url(forResource: resource, withExtension: "tsv"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return parse(data)
    }
}

/// Country and region names by code.
struct Regions: Sendable {
    var countries: [String: String] = [:]
    var regions: [String: String] = [:]

    func countryName(_ cc: String) -> String { countries[cc] ?? cc }
    func regionName(_ cc: String, _ a1: String) -> String? { a1.isEmpty ? nil : regions["\(cc).\(a1)"] }

    static func load() -> Regions {
        guard let url = Bundle.main.url(forResource: "regions", withExtension: "json", subdirectory: "Data")
                ?? Bundle.main.url(forResource: "regions", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: [String: String]] else { return Regions() }
        return Regions(countries: obj["countries"] ?? [:], regions: obj["regions"] ?? [:])
    }
}

/// Flag emoji from an ISO 3166 country code.
func flagEmoji(_ cc: String) -> String {
    let base: UInt32 = 0x1F1E6 - 65
    var s = ""
    for u in cc.uppercased().unicodeScalars where u.value >= 65 && u.value <= 90 {
        if let scalar = UnicodeScalar(base + u.value) { s.unicodeScalars.append(scalar) }
    }
    return s.isEmpty ? "🏳️" : s
}
