import UIKit
import simd

/// The globe seen from inside: land, lakes, borders, the polar axis and the core.
///
/// Every vertex is a direction from the viewer through the rock. Polygons are clipped in 3D against the
/// four sides of the view before projection; clipping in 2D afterwards does not work from inside a sphere.
///
/// The map draws on its own transparent layer so the distance fade erases the map and not the camera image.
final class GlobeView: UIView {
    var camera: ViewCamera?
    /// How present the filled map (ocean, land, borders, axis) is, 0...1.
    var fill: CGFloat = 1
    /// How present the coastlines are, 0...1. The two are animated to crossfade between map modes.
    var lines: CGFloat = 1

    private var geometry: GlobeGeometry?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        contentMode = .redraw
        // The map is soft shapes and thin lines; 1.5x is hard to tell from 2x and paints 44% fewer pixels.
        layer.contentsScale = min(UIScreen.main.scale, 1.5)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setGlobe(_ globe: GlobeData, frame: LocalFrame?, version: Int) {
        guard let frame else { geometry = nil; return }
        if geometry?.version == version { return }
        geometry = GlobeGeometry(globe: globe, frame: frame, version: version)
    }

    // MARK: Colours

    static let ocean = UIColor(red: 0.09, green: 0.30, blue: 0.52, alpha: 0.34)
    static let land = UIColor(red: 0.45, green: 0.66, blue: 0.40, alpha: 0.46)
    static let coast = UIColor(white: 1, alpha: 0.6)
    static let border = UIColor(white: 1, alpha: 0.3)
    static let axis = UIColor(white: 1, alpha: 0.55)
    static let core = UIColor(red: 1, green: 0.55, blue: 0.30, alpha: 1)

    /// 12 steps from 300 km to 17,500 km; each removes 7.4% of the map beneath it.
    static let fadeSteps = 12
    static let fadeStrength: CGFloat = 0.074
    static let fadeRingsKm: [Double] = (0..<fadeSteps).map { 300 * pow(17_500.0 / 300, Double($0) / Double(fadeSteps - 1)) }

    override func draw(_ rect: CGRect) {
        let perfStart = CACurrentMediaTime()
        defer { PerfMonitor.shared.add(.globe, CACurrentMediaTime() - perfStart) }
        guard lines > 0.01 || fill > 0.01, let cam = camera, let g = geometry,
              let ctx = UIGraphicsGetCurrentContext() else { return }
        let planes = cam.frustumPlanes(margin: 6)
        let m = cam.enuToDevice

        func path(_ ring: [SIMD3<Float>], into p: CGMutablePath) {
            let dev = ring.map { m * $0 }
            let clipped = Clip.polygon(dev, planes: planes)
            guard clipped.count >= 3 else { return }
            p.addLines(between: clipped.map(cam.projectClipped))
            p.closeSubpath()
        }

        let below = belowHorizon(cam, planes: planes)

        if fill > 0.01 {
            // Mid-crossfade, composite the fills as one group so overlapping shapes fade together.
            let layered = fill < 0.99
            if layered {
                ctx.saveGState()
                ctx.setAlpha(fill)
                ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            }
            // Ocean everywhere below the horizon.
            if let below {
                ctx.addPath(below)
                ctx.setFillColor(GlobeView.ocean.cgColor)
                ctx.fillPath()
            }
            // Land. The land you stand on fills right up to the horizon: below the horizon, minus its outline's inside.
            let land = CGMutablePath()
            for (i, ring) in g.land.enumerated() where i != g.homeLand { path(ring, into: land) }
            ctx.addPath(land)
            ctx.setFillColor(GlobeView.land.cgColor)
            ctx.fillPath(using: .evenOdd)
            if let home = g.homeLand, let below {
                let p = CGMutablePath()
                p.addPath(below)
                path(g.land[home], into: p)
                ctx.addPath(p)
                ctx.fillPath(using: .evenOdd)
            }
            // Lakes back to water.
            let lakes = CGMutablePath()
            for ring in g.lakes { path(ring, into: lakes) }
            ctx.saveGState()
            ctx.setBlendMode(.copy)
            ctx.addPath(lakes)
            ctx.setFillColor(GlobeView.ocean.cgColor)
            ctx.fillPath()
            ctx.restoreGState()
            if layered {
                ctx.endTransparencyLayer()
                ctx.restoreGState()
            }
        }

        // Coastlines: stroke the rings themselves (not the clip edges, which lie just off screen).
        ctx.setLineJoin(.round)
        if lines > 0.01 {
            let coast = CGMutablePath()
            for ring in g.land { strokeRing(ring, cam: cam, planes: planes, into: coast) }
            ctx.addPath(coast)
            ctx.setStrokeColor(GlobeView.coast.withAlphaComponent(0.6 * lines).cgColor)
            ctx.setLineWidth(1.3 - 0.3 * fill)
            ctx.strokePath()
        }

        if fill > 0.01 {
            ctx.saveGState()
            ctx.setAlpha(fill)
            let lakeShores = CGMutablePath()
            for ring in g.lakes { strokeRing(ring, cam: cam, planes: planes, into: lakeShores) }
            ctx.addPath(lakeShores)
            ctx.setStrokeColor(GlobeView.coast.cgColor)
            ctx.setLineWidth(1)
            ctx.strokePath()

            let borders = CGMutablePath()
            for line in g.borders { strokeLine(line, cam: cam, planes: planes, into: borders) }
            ctx.addPath(borders)
            ctx.setStrokeColor(GlobeView.border.cgColor)
            ctx.setLineWidth(0.8)
            ctx.strokePath()

            drawAxis(ctx, g: g, cam: cam, planes: planes)
            ctx.restoreGState()
        }

        drawFade(ctx, cam: cam, planes: planes)
    }

    /// The part of the screen below the horizon: the view pyramid clipped by the horizontal plane.
    private func belowHorizon(_ cam: ViewCamera, planes: [SIMD3<Float>]) -> CGPath? {
        let down = -cam.upInDevice
        let clipped = Clip.polygon(cam.cornerRays(margin: 6), planes: [down])
        guard clipped.count >= 3 else { return nil }
        let p = CGMutablePath()
        p.addLines(between: clipped.map(cam.projectClipped))
        p.closeSubpath()
        return p
    }

    /// A closed ring: start from its last vertex so the closing edge is drawn too.
    private func strokeRing(_ ring: [SIMD3<Float>], cam: ViewCamera, planes: [SIMD3<Float>], into p: CGMutablePath) {
        guard let last = ring.last else { return }
        strokeSegments(ring, start: last, cam: cam, planes: planes, into: p)
    }

    private func strokeLine(_ line: [SIMD3<Float>], cam: ViewCamera, planes: [SIMD3<Float>], into p: CGMutablePath) {
        guard let first = line.first else { return }
        strokeSegments(line.dropFirst(), start: first, cam: cam, planes: planes, into: p)
    }

    private func strokeSegments<C: Collection>(_ pts: C, start: SIMD3<Float>, cam: ViewCamera, planes: [SIMD3<Float>],
                                               into p: CGMutablePath) where C.Element == SIMD3<Float> {
        let m = cam.enuToDevice
        var a = m * start
        var penDown = false
        for v in pts {
            let b = m * v
            if let (c0, c1, cutStart, cutEnd) = Clip.segment(a, b, planes: planes) {
                if !penDown || cutStart { p.move(to: cam.projectClipped(device: c0)) }
                p.addLine(to: cam.projectClipped(device: c1))
                penDown = !cutEnd
            } else {
                penDown = false
            }
            a = b
        }
    }

    /// A dashed polar axis through a marked core.
    private func drawAxis(_ ctx: CGContext, g: GlobeGeometry, cam: ViewCamera, planes: [SIMD3<Float>]) {
        let m = cam.enuToDevice
        if let (a, b, _, _) = Clip.segment(m * g.northPole, m * g.southPole, planes: planes) {
            ctx.saveGState()
            ctx.setStrokeColor(GlobeView.axis.cgColor)
            ctx.setLineWidth(1.2)
            ctx.setLineDash(phase: 0, lengths: [6, 5])
            ctx.move(to: cam.projectClipped(device: a))
            ctx.addLine(to: cam.projectClipped(device: b))
            ctx.strokePath()
            ctx.restoreGState()
        }
        for pole in [g.northPole, g.southPole] {
            if let p = cam.project(enu: pole), bounds.insetBy(dx: -10, dy: -10).contains(p) {
                ctx.setFillColor(UIColor.white.withAlphaComponent(0.8).cgColor)
                ctx.fillEllipse(in: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6))
            }
        }
        if let p = cam.project(enu: g.core), bounds.insetBy(dx: -20, dy: -20).contains(p) {
            ctx.setStrokeColor(GlobeView.core.cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: CGRect(x: p.x - 9, y: p.y - 9, width: 18, height: 18))
            ctx.setFillColor(GlobeView.core.cgColor)
            ctx.fillEllipse(in: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7))
        }
    }

    /// Erase the map more the further away it is: ~40% left at the antipode.
    /// Each band between two rings is erased once with the combined strength of every ring outside it.
    private func drawFade(_ ctx: CGContext, cam: ViewCamera, planes: [SIMD3<Float>]) {
        let m = cam.enuToDevice
        func cap(_ km: Double) -> [CGPoint] {
            let dep = Geo.depression(theta: Geo.theta(km: km))
            let ring = (0..<96).map { k -> SIMD3<Float> in
                m * SIMD3<Float>(Geo.direction(bearing: Double(k) / 96 * 2 * .pi, depression: dep))
            }
            return Clip.polygon(ring, planes: planes).map(cam.projectClipped)
        }
        let caps = GlobeView.fadeRingsKm.map(cap)
        ctx.saveGState()
        ctx.setBlendMode(.destinationOut)
        for k in 0..<caps.count where caps[k].count >= 3 {
            let p = CGMutablePath()
            p.addLines(between: caps[k]); p.closeSubpath()
            if k + 1 < caps.count, caps[k + 1].count >= 3 {
                p.addLines(between: caps[k + 1]); p.closeSubpath()
            }
            let erased = 1 - pow(1 - GlobeView.fadeStrength, CGFloat(k + 1))
            ctx.addPath(p)
            ctx.setFillColor(UIColor(white: 0, alpha: erased).cgColor)
            ctx.fillPath(using: .evenOdd)
        }
        ctx.restoreGState()
    }
}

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
