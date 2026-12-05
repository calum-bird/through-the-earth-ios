import Foundation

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
