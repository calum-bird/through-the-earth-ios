import UIKit
import simd

/// Everything drawn on top of the map: horizon, compass letters, zenith, city labels,
/// country/ocean/pole names, and the focus arrow.
final class OverlayView: UIView {
    var camera: ViewCamera?
    weak var model: AppModel?

    private var layout = LabelLayout()
    private var texts: [Int: LabelText] = [:]
    private var textsVersion = -1
    private struct MapLabel {
        var dir: SIMD3<Float>
        var text: NSAttributedString
        var stroke: NSAttributedString
        var size: CGSize
        var beside: Bool
    }
    private var mapLabels: (version: Int, items: [MapLabel])?

    /// How present the map's names are (0...1), following the map-mode crossfade.
    var mapLabelAmount: CGFloat = 1

    /// True while any label is part-way through a fade, so the view needs another frame even if the phone is still.
    private(set) var isAnimating = false

    // Labels fade in and out rather than popping. Values run from -appearDelay (just accepted,
    // not yet visible) to 1 (fully shown), moving one unit per `fadeTime`.
    private var cityFade: [Int: Float] = [:]
    private var mapFade: [Int: Float] = [:]
    private var mapShown = Set<Int>()
    private var lastTime: CFTimeInterval = 0
    private static let fadeTime: Float = 0.25
    private static let appearDelay: Float = 0.4

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The city under a tap, among those drawn last frame.
    func hit(_ p: CGPoint) -> Int? { layout.hit(p) }

    // MARK: Style

    static let northRed = UIColor(hex: 0xff6b6b)
    static let focusCyan = UIColor(hex: 0x00e5ff)

    static func dotColor(_ population: Int32) -> UIColor {
        switch population {
        case 10_000_000...: return UIColor(hex: 0xff5a5f)
        case 5_000_000..<10_000_000: return UIColor(hex: 0xffa94d)
        case 2_000_000..<5_000_000: return UIColor(hex: 0xffe066)
        case 1_000_000..<2_000_000: return UIColor(hex: 0x9be15d)
        case 100_000..<1_000_000: return UIColor(hex: 0x74c0fc)
        default: return UIColor(hex: 0xb9c6d6)
        }
    }

    private struct LabelText {
        var name: NSAttributedString
        var nameStroke: NSAttributedString
        var nameWidth: CGFloat
        var distance: NSAttributedString
        var distanceStroke: NSAttributedString
        var size: CGFloat
    }

    /// The dark outline for a piece of text: the same string, stroked. Drawing this under the filled
    /// text reads on any camera image and costs a fraction of a blurred shadow.
    static func stroke(for text: NSAttributedString) -> NSAttributedString {
        let m = NSMutableAttributedString(attributedString: text)
        let all = NSRange(location: 0, length: m.length)
        guard all.length > 0 else { return m }
        let font = m.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
        var alpha: CGFloat = 1
        (m.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor)?.getWhite(nil, alpha: &alpha)
        m.addAttributes([
            .strokeColor: UIColor.black.withAlphaComponent(0.8 * alpha),
            .strokeWidth: 2.6 / (font?.pointSize ?? 14) * 100,   // percent of the font size: about 2.6 pt
            .foregroundColor: UIColor.clear,
        ], range: all)
        return m
    }

    static func drawOutlined(_ text: NSAttributedString, stroke: NSAttributedString? = nil, at p: CGPoint) {
        UIGraphicsGetCurrentContext()?.setLineJoin(.round)
        (stroke ?? OverlayView.stroke(for: text)).draw(at: p)
        text.draw(at: p)
    }

    private func text(for i: Int, model: AppModel) -> LabelText {
        if let t = texts[i] { return t }
        let far = i < model.far.count ? model.far[i] : 0
        let size = LabelStyle.nameSize(far: far)
        let name = NSAttributedString(string: model.data.names[i], attributes: [
            .font: UIFont.systemFont(ofSize: size, weight: .semibold),
            .foregroundColor: UIColor.white,
        ])
        let distance = NSAttributedString(string: model.distanceText(i), attributes: [
            .font: UIFont.systemFont(ofSize: LabelStyle.distanceSize, weight: .medium),
            .foregroundColor: UIColor(white: 0.88, alpha: 1),
        ])
        let t = LabelText(name: name, nameStroke: OverlayView.stroke(for: name), nameWidth: ceil(name.size().width),
                          distance: distance, distanceStroke: OverlayView.stroke(for: distance), size: size)
        if texts.count > 30_000 { texts.removeAll(keepingCapacity: true) }
        texts[i] = t
        return t
    }

    // MARK: Drawing

    override func draw(_ rect: CGRect) {
        let perfStart = CACurrentMediaTime()
        defer { PerfMonitor.shared.add(.overlay, CACurrentMediaTime() - perfStart) }
        guard let cam = camera, let model, let ctx = UIGraphicsGetCurrentContext() else { return }
        if textsVersion != model.geometryVersion {
            texts.removeAll(keepingCapacity: true)
            textsVersion = model.geometryVersion
        }

        drawHorizon(ctx, cam: cam)

        let ready = model.directions.count == model.data.count && !model.directions.isEmpty
        guard ready else { return }

        // After a pause in drawing (the phone was still), carry on as if one frame had passed.
        let now = CACurrentMediaTime()
        let elapsed = now - lastTime
        let step = Float(elapsed > 0.1 ? 1.0 / 60 : max(elapsed, 0)) / OverlayView.fadeTime
        lastTime = now

        if model.focused != nil {
            layout.clear()
        } else {
            model.directions.withUnsafeBufferPointer { dirs in
                model.far.withUnsafeBufferPointer { far in
                    layout.run(camera: cam, directions: dirs, far: far, count: model.cutoffCount, pinned: model.selected) { i, _ in
                        self.text(for: i, model: model).nameWidth
                    }
                }
            }
        }

        PerfMonitor.shared.labels = layout.placed.count
        PerfMonitor.shared.cities = model.cutoffCount
        var live = Set<Int>()
        for l in layout.placed {
            live.insert(l.index)
            cityFade[l.index] = min(1, (cityFade[l.index] ?? -OverlayView.appearDelay) + step)
        }
        // Cities that lost their place fade out where they are.
        for (i, a) in cityFade where !live.contains(i) {
            let na = a - step
            guard na > 0, i < model.directions.count, i != model.focused,
                  let p = cam.project(enu: model.directions[i]) else { cityFade[i] = nil; continue }
            cityFade[i] = na
            drawCity(ctx, PlacedLabel(index: i, point: p, box: .zero, far: model.far[i]), model: model,
                     selected: false, fade: CGFloat(na))
        }
        for l in layout.placed.reversed() {
            let selected = l.index == model.selected
            drawCity(ctx, l, model: model, selected: selected,
                     fade: selected ? 1 : CGFloat(max(0, cityFade[l.index] ?? 1)))
        }

        if let f = model.focused { drawFocus(ctx, cam: cam, model: model, index: f) }
        if mapLabelAmount > 0.01 {
            drawMapLabels(ctx, cam: cam, model: model, step: step)
        } else {
            mapFade.removeAll(keepingCapacity: true)
            mapShown.removeAll(keepingCapacity: true)
        }
        isAnimating = cityFade.values.contains { $0 < 1 } || mapFade.values.contains { $0 < 1 }
    }

    private func drawCity(_ ctx: CGContext, _ l: PlacedLabel, model: AppModel, selected: Bool, color: UIColor? = nil, fade: CGFloat = 1) {
        guard fade > 0 else { return }
        let alpha = LabelStyle.opacity(far: l.far)
        let r = LabelStyle.dotRadius(population: model.data.population[l.index], far: l.far)
        let p = l.point
        ctx.saveGState()
        ctx.setAlpha(alpha * fade)
        // A thin dark rim instead of a blurred shadow.
        ctx.setFillColor(UIColor.black.withAlphaComponent(0.45).cgColor)
        ctx.fillEllipse(in: CGRect(x: p.x - r - 1, y: p.y - r - 1, width: 2 * r + 2, height: 2 * r + 2))
        ctx.setFillColor((color ?? OverlayView.dotColor(model.data.population[l.index])).cgColor)
        ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
        if selected || color != nil {
            ctx.setStrokeColor((color ?? .white).cgColor)
            ctx.setLineWidth(2.5)
            let rr = r + 4
            ctx.strokeEllipse(in: CGRect(x: p.x - rr, y: p.y - rr, width: 2 * rr, height: 2 * rr))
        }

        let t = text(for: l.index, model: model)
        let name: NSAttributedString
        var nameStroke: NSAttributedString? = t.nameStroke
        if selected || color != nil {
            nameStroke = nil
            name = NSAttributedString(string: model.data.names[l.index], attributes: [
                .font: UIFont.systemFont(ofSize: 16, weight: .bold),
                .foregroundColor: color ?? .white,
            ])
        } else {
            name = t.name
        }
        let nameHeight = name.size().height
        // The name's line starts about 11 pt above the dot; the distance follows underneath, ending ~19 pt below.
        let x = p.x + (selected || color != nil ? r + 9 : max(6, r + 4))   // clear of the selection ring
        let nameY = p.y - 12
        OverlayView.drawOutlined(name, stroke: nameStroke, at: CGPoint(x: x, y: nameY))
        OverlayView.drawOutlined(t.distance, stroke: t.distanceStroke, at: CGPoint(x: x, y: nameY + nameHeight - 2))
        ctx.restoreGState()
    }

    private func drawHorizon(_ ctx: CGContext, cam: ViewCamera) {
        let planes = cam.frustumPlanes(margin: 2)
        let m = cam.enuToDevice
        let path = CGMutablePath()
        let steps = 180
        var prev = m * SIMD3<Float>(0, 1, 0)
        for k in 1...steps {
            let b = Float(k) / Float(steps) * 2 * .pi
            let cur = m * SIMD3<Float>(sin(b), cos(b), 0)
            if let (a, c, _, _) = Clip.segment(prev, cur, planes: planes) {
                path.move(to: cam.projectClipped(device: a))
                path.addLine(to: cam.projectClipped(device: c))
            }
            prev = cur
        }
        ctx.addPath(path)
        ctx.setStrokeColor(UIColor(white: 1, alpha: 0.44).cgColor)
        ctx.setLineWidth(1.5)
        ctx.strokePath()

        let letters: [(String, Float, Bool)] = [("N", 0, true), ("NE", 45, false), ("E", 90, true), ("SE", 135, false),
                                                ("S", 180, true), ("SW", 225, false), ("W", 270, true), ("NW", 315, false)]
        for (s, deg, major) in letters {
            let b = deg * .pi / 180
            guard let p = cam.project(enu: SIMD3(sin(b), cos(b), 0)), bounds.insetBy(dx: -20, dy: -20).contains(p) else { continue }
            let color: UIColor = s == "N" ? OverlayView.northRed : UIColor(white: 1, alpha: major ? 0.95 : 0.6)
            let a = NSAttributedString(string: s, attributes: [
                .font: UIFont.systemFont(ofSize: major ? 16 : 12, weight: major ? .bold : .semibold),
                .foregroundColor: color,
            ])
            let sz = a.size()
            OverlayView.drawOutlined(a, at: CGPoint(x: p.x - sz.width / 2, y: p.y - sz.height - 4))
        }

        if let z = cam.project(enu: SIMD3(0, 0, 1)), bounds.insetBy(dx: -10, dy: -10).contains(z) {
            ctx.setStrokeColor(UIColor(white: 1, alpha: 0.5).cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: CGRect(x: z.x - 7, y: z.y - 7, width: 14, height: 14))
        }
    }

    private func buildMapLabels(model: AppModel, frame: LocalFrame) -> [MapLabel] {
        func make(_ name: String, _ kind: GlobeData.Label.Kind, unit: SIMD3<Double>, far: CGFloat, core: Bool = false) -> MapLabel {
            let attrs: [NSAttributedString.Key: Any]
            switch kind {
            case .country:
                attrs = [.font: UIFont.systemFont(ofSize: 11, weight: .semibold), .kern: 1.2,
                         .foregroundColor: UIColor(white: 1, alpha: 0.62 * (1 - 0.4 * far))]
            case .ocean:
                attrs = [.font: UIFont.italicSystemFont(ofSize: 12), .kern: 0.6,
                         .foregroundColor: UIColor(red: 0.62, green: 0.82, blue: 1, alpha: 0.72 * (1 - 0.4 * far))]
            case .pole:
                attrs = [.font: UIFont.systemFont(ofSize: 11, weight: .semibold),
                         .foregroundColor: core ? GlobeView.core : UIColor(white: 1, alpha: 0.8)]
            }
            let text = NSAttributedString(string: kind == .country ? name.uppercased() : name, attributes: attrs)
            return MapLabel(dir: SIMD3<Float>(frame.direction(to: unit)), text: text, stroke: OverlayView.stroke(for: text),
                            size: text.size(), beside: kind == .pole)
        }
        var items = model.globe.labels.map { l in
            make(l.name, l.kind, unit: l.unit, far: CGFloat(centralAngle(frame.origin, l.unit) / .pi))
        }
        items.append(make("Earth's core", .pole, unit: .zero, far: 1, core: true))
        return items
    }

    /// Country, ocean and pole names, placed after the cities and giving way to every city label.
    /// Like cities, a name on screen holds its place until it clearly collides, and fades rather than pops.
    private func drawMapLabels(_ ctx: CGContext, cam: ViewCamera, model: AppModel, step: Float) {
        guard let frame = model.localFrame else { return }
        if mapLabels?.version != model.geometryVersion {
            mapLabels = (model.geometryVersion, buildMapLabels(model: model, frame: frame))
        }
        guard let items = mapLabels?.items else { return }

        func origin(_ item: MapLabel, _ p: CGPoint) -> CGPoint {
            item.beside ? CGPoint(x: p.x + 12, y: p.y - item.size.height / 2)
                        : CGPoint(x: p.x - item.size.width / 2, y: p.y - item.size.height / 2)
        }
        func draw(_ item: MapLabel, at o: CGPoint, fade: Float) {
            guard fade > 0 else { return }
            ctx.saveGState()
            ctx.setAlpha(CGFloat(fade) * mapLabelAmount)
            OverlayView.drawOutlined(item.text, stroke: item.stroke, at: o)
            ctx.restoreGState()
        }

        // Names are decided a little off screen so they are already settled when they slide in.
        let screen = bounds.insetBy(dx: -90, dy: -20)
        var taken = layout.placed.map { $0.box }
        var shown = Set<Int>()
        for (i, item) in items.enumerated() {
            guard let p = cam.project(enu: item.dir), screen.contains(p) else { continue }
            let o = origin(item, p)
            let box = CGRect(origin: o, size: item.size).insetBy(dx: -3, dy: -2)
            let test = mapShown.contains(i) ? box.insetBy(dx: 5, dy: 3) : box.insetBy(dx: -10, dy: -6)
            if taken.contains(where: { $0.intersects(test) }) { continue }
            taken.append(box)
            shown.insert(i)
            let a = min(1, (mapFade[i] ?? -OverlayView.appearDelay) + step)
            mapFade[i] = a
            draw(item, at: o, fade: a)
        }
        for (i, a) in mapFade where !shown.contains(i) {
            let na = a - step
            guard na > 0, i < items.count, let p = cam.project(enu: items[i].dir) else { mapFade[i] = nil; continue }
            mapFade[i] = na
            draw(items[i], at: origin(items[i], p), fade: na)
        }
        mapShown = shown
    }

    // MARK: Focus

    private func drawFocus(_ ctx: CGContext, cam: ViewCamera, model: AppModel, index: Int) {
        let cyan = OverlayView.focusCyan
        let d = cam.toDevice(model.directions[index])
        let inset = bounds.insetBy(dx: 24, dy: 60)
        if let p = cam.project(device: d), inset.contains(p) {
            let l = PlacedLabel(index: index, point: p, box: LabelStyle.box(at: p, nameWidth: 0), far: model.far[index])
            drawCity(ctx, l, model: model, selected: true, color: cyan)
            return
        }
        // Off screen: an arrow on the edge pointing the way to turn.
        var v = CGVector(dx: CGFloat(d.x), dy: CGFloat(-d.y))
        let len = hypot(v.dx, v.dy)
        if len < 1e-4 { v = CGVector(dx: 0, dy: 1) } else { v.dx /= len; v.dy /= len }
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        let edge = bounds.insetBy(dx: 28, dy: 110)
        let tx = v.dx == 0 ? CGFloat.infinity : (v.dx > 0 ? edge.maxX - c.x : edge.minX - c.x) / v.dx
        let ty = v.dy == 0 ? CGFloat.infinity : (v.dy > 0 ? edge.maxY - c.y : edge.minY - c.y) / v.dy
        let t = min(tx, ty)
        let tip = CGPoint(x: c.x + v.dx * t, y: c.y + v.dy * t)
        let angle = atan2(v.dy, v.dx)

        ctx.saveGState()
        ctx.translateBy(x: tip.x, y: tip.y)
        ctx.rotate(by: angle)
        ctx.setFillColor(cyan.cgColor)
        ctx.setStrokeColor(UIColor.black.withAlphaComponent(0.7).cgColor)
        ctx.setLineWidth(1.5)
        ctx.setLineJoin(.round)
        ctx.move(to: CGPoint(x: 12, y: 0))
        ctx.addLine(to: CGPoint(x: -10, y: -11))
        ctx.addLine(to: CGPoint(x: -5, y: 0))
        ctx.addLine(to: CGPoint(x: -10, y: 11))
        ctx.closePath()
        ctx.drawPath(using: .fillStroke)
        ctx.restoreGState()

        let name = NSAttributedString(string: model.data.names[index], attributes: [
            .font: UIFont.systemFont(ofSize: 16, weight: .bold), .foregroundColor: cyan,
        ])
        let dist = NSAttributedString(string: model.distanceText(index), attributes: [
            .font: UIFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: UIColor(white: 0.88, alpha: 1),
        ])
        let ns = name.size(), ds = dist.size()
        let w = max(ns.width, ds.width)
        // Put the text on the inward side of the arrow.
        var origin = CGPoint(x: tip.x - v.dx * 26 - (v.dx > 0.3 ? w : v.dx < -0.3 ? 0 : w / 2),
                             y: tip.y - v.dy * 26 - (v.dy > 0.3 ? ns.height + ds.height : v.dy < -0.3 ? 0 : (ns.height + ds.height) / 2))
        origin.x = min(max(origin.x, 8), bounds.width - w - 8)
        OverlayView.drawOutlined(name, at: origin)
        OverlayView.drawOutlined(dist, at: CGPoint(x: origin.x, y: origin.y + ns.height - 2))
    }
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                  blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
    }
}
