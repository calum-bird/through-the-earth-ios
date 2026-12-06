import Foundation
import simd

/// The Sun, the Moon and the other planets: things drawn where they really are, overhead or through the ground.
enum SkyBody: Int, CaseIterable {
    case sun, moon, mercury, venus, mars, jupiter, saturn, uranus, neptune

    var name: String {
        switch self {
        case .sun: return "Sun"
        case .moon: return "Moon"
        case .mercury: return "Mercury"
        case .venus: return "Venus"
        case .mars: return "Mars"
        case .jupiter: return "Jupiter"
        case .saturn: return "Saturn"
        case .uranus: return "Uranus"
        case .neptune: return "Neptune"
        }
    }

    var isPlanet: Bool { self != .sun && self != .moon }
}

/// The groups of things in the sky that settings can switch on and off.
enum SkyLayer: String, CaseIterable {
    case sun, moon, planets, stars

    var title: String {
        switch self {
        case .sun: return "Sun"
        case .moon: return "Moon"
        case .planets: return "Planets"
        case .stars: return "Stars and constellations"
        }
    }

    /// Whether a layer is drawn. Until the user chooses, the Sun always is, and the rest only at night,
    /// when they can be seen; once the user has switched a layer on or off, that choice stands.
    func isShown(choice: Bool?, night: Bool) -> Bool {
        choice ?? (self == .sun || night)
    }
}

extension SkyBody {
    var layer: SkyLayer { self == .sun ? .sun : self == .moon ? .moon : .planets }
}

/// Where the sky's bodies are, to about a tenth of a degree: a fifth of the Moon's width, and far
/// finer than a phone's compass. Checked against JPL Horizons for 2019, 2026 and 2031.
///
/// The Sun and planets come from JPL's "approximate positions of the planets" (mean orbits with
/// linear rates, good from 1800 to 2050); the Moon from the Astronomical Almanac's short series.
enum Sky {
    /// Where a body is at a moment, as a point in the Earth's own frame (x through 0°,0°; z through the
    /// North Pole), in Earth radii. Everything but the Moon is put far enough away not to matter.
    static func position(of body: SkyBody, at date: Date) -> SIMD3<Double> {
        let (days, t) = clock(date)
        // Ecliptic coordinates of date, seen from the Earth's centre.
        if body == .moon { return eclipticToEarth(moon(t), days, t) }
        return eclipticToEarth(simd_normalize(precess(j2000Ecliptic(of: body, t), t)) * 1e9, days, t)
    }

    /// Turns a direction against the stars (the equator and equinox of 2000, as star catalogues give)
    /// into the Earth's own frame at a moment. The stars are far enough that where you stand changes nothing.
    static func starsToEarth(at date: Date) -> simd_double3x3 {
        let (days, t) = clock(date)
        func turn(_ v: SIMD3<Double>) -> SIMD3<Double> {
            eclipticToEarth(precess(rotateX(v, by: -radians(tiltIn2000)), t), days, t)
        }
        return simd_double3x3(columns: (turn(SIMD3(1, 0, 0)), turn(SIMD3(0, 1, 0)), turn(SIMD3(0, 0, 1))))
    }

    /// Turns a direction against the stars into east, north, up for a place on the Earth.
    static func starsToLocal(at date: Date, frame: LocalFrame) -> simd_double3x3 {
        simd_double3x3(rows: [frame.east, frame.north, frame.up]) * starsToEarth(at: date)
    }

    /// The direction to the Sun or a planet from the Earth's centre, against the stars as catalogues give them.
    static func catalogueDirection(of body: SkyBody, at date: Date) -> SIMD3<Double> {
        precondition(body != .moon)
        return rotateX(simd_normalize(j2000Ecliptic(of: body, clock(date).t)), by: radians(tiltIn2000))
    }

    // MARK: Frames

    private static let tiltIn2000 = 23.439291

    /// Days since the start of 2000 by the clock, and centuries since then in uniform time.
    private static func clock(_ date: Date) -> (days: Double, t: Double) {
        let days = date.timeIntervalSince1970 / 86_400 + 2_440_587.5 - 2_451_545.0
        return (days, (days + 69.2 / 86_400) / 36_525)
    }

    /// The Sun or a planet from the Earth's centre, in au, against the ecliptic and equinox of 2000.
    private static func j2000Ecliptic(of body: SkyBody, _ t: Double) -> SIMD3<Double> {
        (body == .sun ? .zero : heliocentric(Sky.orbits[body]!, t)) - heliocentric(Sky.earth, t)
    }

    /// The equinox drifts along the ecliptic by 1.4° a century; turn a direction from 2000's to today's.
    private static func precess(_ v: SIMD3<Double>, _ t: Double) -> SIMD3<Double> {
        rotateZ(v, by: radians(1.396971 * t + 0.0003086 * t * t))
    }

    /// Tilt from the ecliptic of date to the equator, then turn with the Earth.
    private static func eclipticToEarth(_ p: SIMD3<Double>, _ days: Double, _ t: Double) -> SIMD3<Double> {
        let siderealTime = radians((280.46061837 + 360.98564736629 * days + 0.000387933 * t * t)
            .truncatingRemainder(dividingBy: 360))
        return rotateZ(rotateX(p, by: radians(tiltIn2000 - 0.0130042 * t)), by: -siderealTime)
    }

    /// The direction to a body from a place on the Earth, as a unit vector in east, north, up.
    /// The Moon is close enough that where you stand shifts it by up to a degree; this allows for that.
    static func direction(of body: SkyBody, at date: Date, frame: LocalFrame) -> SIMD3<Double> {
        simd_normalize(frame.direction(to: position(of: body, at: date)))
    }

    /// Night runs from sunset to sunrise: the Sun's upper edge below a level horizon, allowing for the
    /// half degree by which the air lifts it. That puts its centre 0.833° down.
    static func isNight(sun direction: SIMD3<Double>) -> Bool {
        direction.z < -sin(radians(0.833))
    }

    /// How much of the Moon's face is lit, from 0 (new) to 1 (full).
    static func moonLitFraction(at date: Date) -> Double {
        let sun = simd_normalize(position(of: .sun, at: date))
        let moon = simd_normalize(position(of: .moon, at: date))
        return (1 - simd_dot(sun, moon)) / 2
    }

    // MARK: Orbits

    /// A mean orbit at 2000 and how it changes per century: semi-major axis (au), eccentricity,
    /// inclination, mean longitude, longitude of perihelion and of the ascending node (degrees).
    private struct Orbit {
        var a: (Double, Double), e: (Double, Double), i: (Double, Double)
        var l: (Double, Double), peri: (Double, Double), node: (Double, Double)
    }

    /// The Earth–Moon barycentre, which is within 5,000 km of the Earth: nothing at these distances.
    private static let earth = Orbit(a: (1.00000261, 0.00000562), e: (0.01671123, -0.00004392), i: (-0.00001531, -0.01294668),
                                     l: (100.46457166, 35999.37244981), peri: (102.93768193, 0.32327364), node: (0, 0))

    private static let orbits: [SkyBody: Orbit] = [
        .mercury: Orbit(a: (0.38709927, 0.00000037), e: (0.20563593, 0.00001906), i: (7.00497902, -0.00594749),
                        l: (252.25032350, 149472.67411175), peri: (77.45779628, 0.16047689), node: (48.33076593, -0.12534081)),
        .venus: Orbit(a: (0.72333566, 0.00000390), e: (0.00677672, -0.00004107), i: (3.39467605, -0.00078890),
                      l: (181.97909950, 58517.81538729), peri: (131.60246718, 0.00268329), node: (76.67984255, -0.27769418)),
        .mars: Orbit(a: (1.52371034, 0.00001847), e: (0.09339410, 0.00007882), i: (1.84969142, -0.00813131),
                     l: (-4.55343205, 19140.30268499), peri: (-23.94362959, 0.44441088), node: (49.55953891, -0.29257343)),
        .jupiter: Orbit(a: (5.20288700, -0.00011607), e: (0.04838624, -0.00013253), i: (1.30439695, -0.00183714),
                        l: (34.39644051, 3034.74612775), peri: (14.72847983, 0.21252668), node: (100.47390909, 0.20469106)),
        .saturn: Orbit(a: (9.53667594, -0.00125060), e: (0.05386179, -0.00050991), i: (2.48599187, 0.00193609),
                       l: (49.95424423, 1222.49362201), peri: (92.59887831, -0.41897216), node: (113.66242448, -0.28867794)),
        .uranus: Orbit(a: (19.18916464, -0.00196176), e: (0.04725744, -0.00004397), i: (0.77263783, -0.00242939),
                       l: (313.23810451, 428.48202785), peri: (170.95427630, 0.40805281), node: (74.01692503, 0.04240589)),
        .neptune: Orbit(a: (30.06992276, 0.00026291), e: (0.00859048, 0.00005105), i: (1.77004347, 0.00035372),
                        l: (-55.12002969, 218.45945325), peri: (44.96476227, -0.32241464), node: (131.78422574, -0.00508664)),
    ]

    /// Position around the Sun, in au, against the ecliptic and equinox of 2000.
    private static func heliocentric(_ o: Orbit, _ t: Double) -> SIMD3<Double> {
        func at(_ v: (Double, Double)) -> Double { v.0 + v.1 * t }
        let a = at(o.a), e = at(o.e)
        let i = radians(at(o.i)), node = radians(at(o.node))
        let perihelion = radians(at(o.peri) - at(o.node))
        let mean = radians((at(o.l) - at(o.peri)).truncatingRemainder(dividingBy: 360))

        // Kepler's equation, by Newton's method: these orbits are nearly round, so it settles at once.
        var anomaly = mean
        for _ in 0..<10 { anomaly -= (anomaly - e * sin(anomaly) - mean) / (1 - e * cos(anomaly)) }
        let x = a * (cos(anomaly) - e), y = a * (1 - e * e).squareRoot() * sin(anomaly)

        let cw = cos(perihelion), sw = sin(perihelion), cn = cos(node), sn = sin(node), ci = cos(i), si = sin(i)
        return SIMD3((cw * cn - sw * sn * ci) * x + (-sw * cn - cw * sn * ci) * y,
                     (cw * sn + sw * cn * ci) * x + (-sw * sn + cw * cn * ci) * y,
                     sw * si * x + cw * si * y)
    }

    /// The Moon from the Earth's centre, in Earth radii, against the ecliptic and equinox of date.
    private static func moon(_ t: Double) -> SIMD3<Double> {
        func s(_ a: Double, _ rate: Double) -> Double { sin(radians(a + rate * t)) }
        func c(_ a: Double, _ rate: Double) -> Double { cos(radians(a + rate * t)) }
        let longitude = 218.32 + 481267.881 * t + 6.29 * s(135.0, 477198.87) - 1.27 * s(259.3, -413335.36)
            + 0.66 * s(235.7, 890534.22) + 0.21 * s(269.9, 954397.74) - 0.19 * s(357.5, 35999.05) - 0.11 * s(186.5, 966404.03)
        let latitude = 5.13 * s(93.3, 483202.02) + 0.28 * s(228.2, 960400.89) - 0.28 * s(318.3, 6003.15) - 0.17 * s(217.6, -407332.21)
        let parallax = 0.9508 + 0.0518 * c(135.0, 477198.87) + 0.0095 * c(259.3, -413335.36)
            + 0.0078 * c(235.7, 890534.22) + 0.0028 * c(269.9, 954397.74)
        let r = 1 / sin(radians(parallax)), l = radians(longitude), b = radians(latitude)
        return SIMD3(r * cos(b) * cos(l), r * cos(b) * sin(l), r * sin(b))
    }

    private static func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }

    private static func rotateX(_ v: SIMD3<Double>, by angle: Double) -> SIMD3<Double> {
        SIMD3(v.x, v.y * cos(angle) - v.z * sin(angle), v.y * sin(angle) + v.z * cos(angle))
    }

    private static func rotateZ(_ v: SIMD3<Double>, by angle: Double) -> SIMD3<Double> {
        SIMD3(v.x * cos(angle) - v.y * sin(angle), v.x * sin(angle) + v.y * cos(angle), v.z)
    }
}
