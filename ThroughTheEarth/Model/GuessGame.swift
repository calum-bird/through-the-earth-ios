import Foundation
import simd

/// How well known the cities in a round are, by population.
enum Difficulty: Int, CaseIterable, Identifiable {
    case easy, medium, hard

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .easy: return "Easy"
        case .medium: return "Medium"
        case .hard: return "Hard"
        }
    }

    var caption: String {
        switch self {
        case .easy: return "Over 5M people"
        case .medium: return "1M to 5M"
        case .hard: return "300k to 1M"
        }
    }

    /// Cities asked for have at least `lowerBound` people and fewer than `upperBound`.
    var population: Range<Int> {
        switch self {
        case .easy: return 5_000_000..<Int.max
        case .medium: return 1_000_000..<5_000_000
        case .hard: return 300_000..<1_000_000
        }
    }
}

/// One locked-in guess.
struct GuessResult: Equatable {
    var target: Int
    /// Where the line of sight left the Earth, as a unit vector from its centre.
    var point: SIMD3<Double>
    /// Surface distance from that point to the target.
    var missKm: Double
    /// The city over 100k nearest that point, and how far from it.
    var nearest: Int?
    var nearestKm: Double
}

/// The guessing game: name a city, hide the map, and score where the phone points.
enum GuessState: Equatable {
    /// The difficulty menu is open.
    case choosing
    case aiming(target: Int)
    case revealed(GuessResult)
}

enum GuessGame {
    /// Nearer cities are all squashed onto the horizon, so they are never asked for.
    static let minTargetKm: Float = 500
    /// The line of sight must dip this far (as -z of a unit vector, about 0.25°) to count as entering the ground.
    static let minDip: Float = 0.0044
    /// "You pointed near X" names the nearest city of at least this size.
    static let landmarkPopulation = 100_000

    /// Where a line of sight (a unit vector in east, north, up) leaves the Earth, or nil at or above the horizon.
    static func exitPoint(frame: LocalFrame, aim: SIMD3<Float>) -> SIMD3<Double>? {
        guard aim.z < -minDip else { return nil }
        return frame.exit(enu: simd_normalize(SIMD3<Double>(aim)))
    }

    /// A random city in the difficulty's population band, far enough away, not asked before if any are left.
    static func pickTarget<G: RandomNumberGenerator>(data: CityData, distanceKm: [Float], difficulty: Difficulty,
                                                     excluding: Set<Int>, using rng: inout G) -> Int? {
        let band = difficulty.population
        let start = data.prefixCount(atLeast: band.upperBound)
        let end = min(data.prefixCount(atLeast: band.lowerBound), distanceKm.count)
        guard start < end else { return nil }
        let far = (start..<end).filter { distanceKm[$0] >= minTargetKm }
        let fresh = far.filter { !excluding.contains($0) }
        return (fresh.isEmpty ? far : fresh).randomElement(using: &rng)
    }

    /// The nearest of the first `count` cities to a point on the Earth.
    static func nearest(to point: SIMD3<Double>, data: CityData, among count: Int) -> (index: Int, km: Double)? {
        let p = SIMD3<Float>(point)
        var best = -1
        var bestDot = -Float.infinity
        data.unit.withUnsafeBufferPointer { unit in
            for i in 0..<min(count, unit.count) {
                let d = simd_dot(unit[i], p)
                if d > bestDot { bestDot = d; best = i }
            }
        }
        guard best >= 0 else { return nil }
        return (best, Geo.surfaceKm(theta: centralAngle(SIMD3<Double>(data.unit[best]), point)))
    }

    static func result(target: Int, point: SIMD3<Double>, data: CityData) -> GuessResult {
        let miss = Geo.surfaceKm(theta: centralAngle(SIMD3<Double>(data.unit[target]), point))
        let near = nearest(to: point, data: data, among: data.prefixCount(atLeast: landmarkPopulation))
        return GuessResult(target: target, point: point, missKm: miss, nearest: near?.index, nearestKm: near?.km ?? 0)
    }
}

/// The last second of lines of sight. Tapping the button nudges the phone, so a guess is scored
/// on where it pointed a moment before the tap.
struct AimTrace {
    static let lead = 0.25
    static let keep = 1.0
    private var samples: [(time: Double, aim: SIMD3<Float>)] = []

    var latest: SIMD3<Float>? { samples.last?.aim }

    mutating func add(_ aim: SIMD3<Float>, at time: Double) {
        samples.append((time, aim))
        if let first = samples.firstIndex(where: { $0.time >= time - AimTrace.keep }), first > 0 {
            samples.removeFirst(first)
        }
    }

    /// The line of sight `lead` seconds before `time`, or the oldest one known.
    func aim(before time: Double) -> SIMD3<Float>? {
        (samples.last { $0.time <= time - AimTrace.lead } ?? samples.first)?.aim
    }

    mutating func clear() { samples.removeAll(keepingCapacity: true) }
}
