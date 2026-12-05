import Foundation

/// Linear scan over lower-cased, accent-stripped names: exact match, then prefix, then word match, top 25.
/// Text after a comma filters by country or region, as in "Paris, US" or "Springfield, IL".
final class CitySearch: @unchecked Sendable {
    let data: CityData
    let regions: Regions
    private let keys: [String]

    init(data: CityData, regions: Regions) {
        self.data = data
        self.regions = regions
        keys = data.names.map(CitySearch.normalize)
    }

    static func normalize(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    func search(_ query: String, limit: Int = 25) -> [Int] {
        let parts = query.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false)
        let q = CitySearch.normalize(parts[0].trimmingCharacters(in: .whitespaces))
        guard !q.isEmpty else { return [] }
        let filter = parts.count > 1 ? CitySearch.normalize(parts[1].trimmingCharacters(in: .whitespaces)) : ""
        let place = filter.isEmpty ? nil : placeFilter(filter)

        var exact = [Int](), prefix = [Int](), word = [Int]()
        let wordNeedles = [" " + q, "-" + q, "(" + q, "'" + q]
        for i in 0..<keys.count {
            let k = keys[i]
            guard k.contains(q) else { continue }
            if let place, !place(i) { continue }
            if k == q {
                exact.append(i)
                if exact.count >= limit { break }
            } else if k.hasPrefix(q) {
                if prefix.count < limit { prefix.append(i) }
            } else if word.count < limit, wordNeedles.contains(where: { k.contains($0) }) {
                word.append(i)
            }
        }
        return Array((exact + prefix + word).prefix(limit))
    }

    /// Matches a country code, a region code, or the start of a country or region name.
    private func placeFilter(_ f: String) -> (Int) -> Bool {
        var countryCodes = Set<String>()
        var regionKeys = Set<String>()  // "CC.A1"
        let upper = f.uppercased()
        for (cc, name) in regions.countries {
            if cc == upper || CitySearch.normalize(name).hasPrefix(f) { countryCodes.insert(cc) }
        }
        if f == "uk" { countryCodes.insert("GB") }
        for (key, name) in regions.regions {
            let a1 = key.split(separator: ".").last.map(String.init) ?? ""
            if a1 == upper || CitySearch.normalize(name).hasPrefix(f) { regionKeys.insert(key) }
        }
        let data = self.data
        return { i in
            let cc = data.country[i]
            if countryCodes.contains(cc) { return true }
            return regionKeys.contains("\(cc).\(data.admin1[i])")
        }
    }
}
