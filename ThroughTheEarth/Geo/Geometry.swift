import Foundation
import simd

/// The Earth is treated as a unit sphere; the viewer's altitude is ignored.
enum Earth {
    static let radiusKm = 6371.0
}

/// Unit vector from the Earth's centre (x through 0°,0°; z through the North Pole).
@inline(__always)
func unitVector(lat: Double, lon: Double) -> SIMD3<Double> {
    let phi = lat * .pi / 180, lam = lon * .pi / 180
    return SIMD3(cos(phi) * cos(lam), cos(phi) * sin(lam), sin(phi))
}

/// Angle between two unit vectors at the Earth's centre, robust near 0 and π.
@inline(__always)
func centralAngle(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
    atan2(simd_length(simd_cross(a, b)), simd_dot(a, b))
}

/// The viewer's local east / north / up frame.
struct LocalFrame {
    let origin: SIMD3<Double>
    let east: SIMD3<Double>
    let north: SIMD3<Double>
    let up: SIMD3<Double>
    let lat: Double
    let lon: Double

    init(lat: Double, lon: Double) {
        self.lat = lat
        self.lon = lon
        let phi = lat * .pi / 180, lam = lon * .pi / 180
        origin = unitVector(lat: lat, lon: lon)
        up = origin
        east = SIMD3(-sin(lam), cos(lam), 0)
        north = SIMD3(-sin(phi) * cos(lam), -sin(phi) * sin(lam), cos(phi))
    }

    /// Rotate an Earth-frame vector into east, north, up.
    @inline(__always)
    func enu(_ v: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(simd_dot(v, east), simd_dot(v, north), simd_dot(v, up))
    }

    /// The straight line from the viewer to a point on (or in) the Earth, in east, north, up.
    /// Its length is the chord in Earth radii.
    @inline(__always)
    func direction(to point: SIMD3<Double>) -> SIMD3<Double> {
        enu(point - origin)
    }

    func direction(lat: Double, lon: Double) -> SIMD3<Double> {
        direction(to: unitVector(lat: lat, lon: lon))
    }

    /// Where a line of sight (a unit vector in east, north, up) comes out of the Earth again,
    /// as a unit vector from the centre. Nil when it looks at or above the horizon.
    func exit(enu d: SIMD3<Double>) -> SIMD3<Double>? {
        guard d.z < 0 else { return nil }
        let world = east * d.x + north * d.y + up * d.z
        // From the surface, a unit direction dipping by d.z travels a chord of -2·d.z radii.
        return simd_normalize(origin - world * (2 * d.z))
    }
}

enum Geo {
    /// How far below the horizon a place a central angle θ away appears: θ / 2.
    static func depression(theta: Double) -> Double { theta / 2 }

    /// Straight-line distance through the rock.
    static func chordKm(theta: Double) -> Double { 2 * Earth.radiusKm * sin(theta / 2) }

    /// The distance shown on screen is the surface distance.
    static func surfaceKm(theta: Double) -> Double { Earth.radiusKm * theta }

    /// Central angle for a surface distance.
    static func theta(km: Double) -> Double { km / Earth.radiusKm }

    /// The direction, in east/north/up, of something at depression `dep` below the horizon,
    /// on compass bearing `bearing` (radians clockwise from north).
    static func direction(bearing: Double, depression dep: Double) -> SIMD3<Double> {
        SIMD3(sin(bearing) * cos(dep), cos(bearing) * cos(dep), -sin(dep))
    }

    /// Haversine-free surface distance between two lat/lon points, in km.
    static func surfaceKm(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        surfaceKm(theta: centralAngle(unitVector(lat: lat1, lon: lon1), unitVector(lat: lat2, lon: lon2)))
    }
}
