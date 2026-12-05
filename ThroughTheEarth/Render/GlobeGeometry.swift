import simd

/// Map geometry for one viewer position: every vertex as an east/north/up chord vector.
struct GlobeGeometry {
    let version: Int
    var land: [[SIMD3<Float>]]
    var lakes: [[SIMD3<Float>]]
    var borders: [[SIMD3<Float>]]
    /// The land polygon the viewer stands on, if any.
    var homeLand: Int?
    var northPole: SIMD3<Float>
    var southPole: SIMD3<Float>
    var core: SIMD3<Float>

    init(globe: GlobeData, frame: LocalFrame, version: Int) {
        self.version = version
        func conv(_ pts: [SIMD3<Double>]) -> [SIMD3<Float>] { pts.map { SIMD3<Float>(frame.direction(to: $0)) } }
        land = globe.land.map { conv($0.points) }
        lakes = globe.lakes.map { conv($0.points) }
        borders = globe.borders.map(conv)
        homeLand = globe.land.firstIndex { ringContains($0.lonLat, lon: frame.lon, lat: frame.lat) }
        northPole = SIMD3<Float>(frame.direction(to: SIMD3(0, 0, 1)))
        southPole = SIMD3<Float>(frame.direction(to: SIMD3(0, 0, -1)))
        core = SIMD3<Float>(frame.direction(to: .zero))
    }
}
