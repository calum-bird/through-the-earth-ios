import UIKit
import simd

/// Everything shown on top of the map: horizon, compass letters, zenith, city labels,
/// country/ocean/pole names, the focus arrow, and the guessing game's crosshair and aim mark.
///
/// Nothing here is repainted per frame. Each label is drawn once into its own layer; every frame the
/// layers are only moved and faded, which the GPU does. Text is rasterised when a label first appears.
final class OverlayView: UIView {
    var camera: ViewCamera?
    weak var model: AppModel?

    /// How present the map's names are (0...1), following the map-mode crossfade.
    var mapLabelAmount: CGFloat = 1

    /// True while any label is part-way through a fade, so the view needs another frame even if the phone is still.
    private(set) var isAnimating = false

    private var layout = LabelLayout()
    private var texts: [Int: LabelText] = [:]
    private var version = -1
    private let scale = UIScreen.main.scale

    private enum CityStyle { case normal, selected, focus }
    private struct CitySprite {
        let layer: CALayer
        var style: CityStyle
    }
    private var cityLayers: [Int: CitySprite] = [:]

    private struct MapLabel {
        var dir: SIMD3<Float>
        var text: NSAttributedString
        var stroke: NSAttributedString
        var size: CGSize
        var beside: Bool
    }
    private var mapLabels: [MapLabel] = []
    private var mapLayers: [Int: CALayer] = [:]

    // Labels fade in and out rather than popping. Values run from -appearDelay (just accepted,
    // not yet visible) to 1 (fully shown), moving one unit per `fadeTime`.
    private var cityFade: [Int: Float] = [:]
    private var mapFade: [Int: Float] = [:]
    private var mapShown = Set<Int>()
    private var lastTime: CFTimeInterval = 0
    private static let fadeTime: Float = 0.25
    private static let appearDelay: Float = 0.4

    // Fixed furniture.
    private let horizon = CALayer()
    private let zenith = CALayer()
    private var letters: [(layer: CALayer, dir: SIMD3<Float>, size: CGSize)] = []
    private let mapRoot = CALayer()
    private let cityRoot = CALayer()
    private let skyRoot = CALayer()
    /// The Sun, Moon and planets: a disc and a name each, made the first time one comes into view.
    private var skyLayers: [SkyBody: (disc: CALayer, name: CALayer)] = [:]
    /// Names of bright stars and constellations on screen, by their index in the star data's labels.
    private var starNameLayers: [Int: CALayer] = [:]
    /// The lit fraction the Moon's disc was last drawn for.
    private var moonDrawnFor = -1.0
    private let arrow = CALayer()
    private let focusText = CALayer()
    /// Where this frame's marks sit that are not ordinary city labels (the focused city or its arrow
    /// and text, the aim mark), so that country and ocean names give way to them too.
    private var reserved: [CGRect] = []
    private var focusTextIndex: Int?
    private let crosshair = CALayer()
    private let aimMark = CALayer()
    /// Where the centre of the aim mark's ring sits inside its sprite.
    private var aimAnchor = CGPoint.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear

        horizon.backgroundColor = UIColor(white: 1, alpha: 0.44).cgColor
        horizon.bounds = CGRect(x: 0, y: 0, width: 6000, height: 1.5)
        horizon.allowsEdgeAntialiasing = true
        for l in [horizon, zenith, mapRoot, skyRoot, cityRoot, arrow, focusText, aimMark, crosshair] { layer.addSublayer(l) }
        buildFurniture()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The city under a tap, among those shown last frame.
    func hit(_ p: CGPoint) -> Int? { layout.hit(p) }

    // MARK: Style

    static let northRed = UIColor(hex: 0xff6b6b)
    static let focusCyan = UIColor(hex: 0x00e5ff)
    static let aimYellow = UIColor(hex: 0xffd43b)

    /// Every city's dot is the same colour; its size alone says how big the city is.
    static let dotColor = UIColor.white

    private struct LabelText {
        var name: NSAttributedString
        var nameStroke: NSAttributedString
        var nameWidth: CGFloat
        var distance: NSAttributedString
        var distanceStroke: NSAttributedString
    }

    /// The dark outline for a piece of text: the same string, stroked, drawn under the filled text
    /// so it reads on any camera image.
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
        let name = NSAttributedString(string: model.data.names[i], attributes: [
            .font: UIFont.systemFont(ofSize: LabelStyle.nameSize(far: far), weight: .semibold),
            .foregroundColor: UIColor.white,
        ])
        let distance = NSAttributedString(string: model.distanceText(i), attributes: [
            .font: UIFont.systemFont(ofSize: LabelStyle.distanceSize, weight: .medium),
            .foregroundColor: UIColor(white: 0.88, alpha: 1),
        ])
        let t = LabelText(name: name, nameStroke: OverlayView.stroke(for: name), nameWidth: ceil(name.size().width),
                          distance: distance, distanceStroke: OverlayView.stroke(for: distance))
        if texts.count > 30_000 { texts.removeAll(keepingCapacity: true) }
        texts[i] = t
        return t
    }

    // MARK: Sprites

    /// Draw once into an image at screen resolution.
    private func render(_ size: CGSize, _ draw: (CGContext) -> Void) -> CGImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { draw($0.cgContext) }.cgImage
    }

    private func setImage(_ layer: CALayer, _ image: CGImage?, _ size: CGSize) {
        layer.contents = image
        layer.contentsScale = scale
        layer.bounds = CGRect(origin: .zero, size: size)
        layer.anchorPoint = .zero
    }

    /// Position a sprite by its top-left corner, snapped to whole pixels so text stays crisp.
    private func place(_ layer: CALayer, _ origin: CGPoint) {
        layer.position = CGPoint(x: (origin.x * scale).rounded() / scale, y: (origin.y * scale).rounded() / scale)
    }

    /// Where a city's dot sits inside its sprite.
    private static let cityAnchor = CGPoint(x: 18, y: 18)

    private func citySprite(_ i: Int, style: CityStyle, model: AppModel) -> (CGImage?, CGSize) {
        let t = text(for: i, model: model)
        let r = LabelStyle.dotRadius(population: model.data.population[i], far: model.far[i])
        let marked = style != .normal
        let tint: UIColor? = style == .focus ? OverlayView.focusCyan : nil
        let name = marked
            ? NSAttributedString(string: model.data.names[i], attributes: [
                .font: UIFont.systemFont(ofSize: 16, weight: .bold), .foregroundColor: tint ?? .white])
            : t.name
        let nameSize = name.size()
        // The name's line starts about 11 pt above the dot; the distance follows underneath, ending ~19 pt below.
        let x = marked ? r + 9 : max(6, r + 4)   // marked labels sit clear of the ring
        let a = OverlayView.cityAnchor
        let size = CGSize(width: ceil(a.x + x + max(nameSize.width, t.distance.size().width) + 4), height: 44)
        let image = render(size) { ctx in
            // A thin dark rim, then the dot.
            ctx.setFillColor(UIColor.black.withAlphaComponent(0.45).cgColor)
            ctx.fillEllipse(in: CGRect(x: a.x - r - 1, y: a.y - r - 1, width: 2 * r + 2, height: 2 * r + 2))
            ctx.setFillColor((tint ?? OverlayView.dotColor).cgColor)
            ctx.fillEllipse(in: CGRect(x: a.x - r, y: a.y - r, width: 2 * r, height: 2 * r))
            if marked {
                ctx.setStrokeColor((tint ?? .white).cgColor)
                ctx.setLineWidth(2.5)
                let rr = r + 4
                ctx.strokeEllipse(in: CGRect(x: a.x - rr, y: a.y - rr, width: 2 * rr, height: 2 * rr))
            }
            let top = a.y - 12
            OverlayView.drawOutlined(name, stroke: marked ? nil : t.nameStroke, at: CGPoint(x: a.x + x, y: top))
            OverlayView.drawOutlined(t.distance, stroke: t.distanceStroke, at: CGPoint(x: a.x + x, y: top + nameSize.height - 2))
        }
        return (image, size)
    }

    private func show(city i: Int, at p: CGPoint, style: CityStyle, opacity: CGFloat, model: AppModel) {
        let sprite: CitySprite
        if let s = cityLayers[i], s.style == style {
            sprite = s
        } else {
            let layer = cityLayers[i]?.layer ?? {
                let l = CALayer()
                cityRoot.addSublayer(l)
                return l
            }()
            let (image, size) = citySprite(i, style: style, model: model)
            setImage(layer, image, size)
            // Bigger cities (lower row numbers) sit on top; a marked one sits above them all.
            layer.zPosition = style == .normal ? -CGFloat(i) * 1e-4 : 10
            sprite = CitySprite(layer: layer, style: style)
            cityLayers[i] = sprite
        }
        place(sprite.layer, CGPoint(x: p.x - OverlayView.cityAnchor.x, y: p.y - OverlayView.cityAnchor.y))
        sprite.layer.opacity = Float(opacity)
    }

    private func removeCity(_ i: Int) {
        cityLayers.removeValue(forKey: i)?.layer.removeFromSuperlayer()
    }

    private func textSprite(_ text: NSAttributedString, stroke: NSAttributedString? = nil) -> (CGImage?, CGSize) {
        let s = text.size()
        let size = CGSize(width: ceil(s.width) + 6, height: ceil(s.height) + 6)
        return (render(size) { _ in OverlayView.drawOutlined(text, stroke: stroke, at: CGPoint(x: 3, y: 3)) }, size)
    }

    private func buildFurniture() {
        let names: [(String, Float, Bool)] = [("N", 0, true), ("NE", 45, false), ("E", 90, true), ("SE", 135, false),
                                              ("S", 180, true), ("SW", 225, false), ("W", 270, true), ("NW", 315, false)]
        for (s, deg, major) in names {
            let color: UIColor = s == "N" ? OverlayView.northRed : UIColor(white: 1, alpha: major ? 0.95 : 0.6)
            let text = NSAttributedString(string: s, attributes: [
                .font: UIFont.systemFont(ofSize: major ? 16 : 12, weight: major ? .bold : .semibold),
                .foregroundColor: color,
            ])
            let l = CALayer()
            let (image, size) = textSprite(text)
            setImage(l, image, size)
            layer.insertSublayer(l, below: mapRoot)
            let b = deg * .pi / 180
            letters.append((l, SIMD3(sin(b), cos(b), 0), size))
        }

        let ring = CGSize(width: 18, height: 18)
        setImage(zenith, render(ring) { ctx in
            ctx.setStrokeColor(UIColor(white: 1, alpha: 0.5).cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: CGRect(x: 2, y: 2, width: 14, height: 14))
        }, ring)

        // The focus arrow points along +x; its tip is 12 pt right of the layer's anchor.
        let box = CGSize(width: 28, height: 28)
        arrow.contents = render(box) { ctx in
            ctx.translateBy(x: 14, y: 14)
            ctx.setFillColor(OverlayView.focusCyan.cgColor)
            ctx.setStrokeColor(UIColor.black.withAlphaComponent(0.7).cgColor)
            ctx.setLineWidth(1.5)
            ctx.setLineJoin(.round)
            // A head on a shaft: a bare dart reads as a triangle pointing the wrong way at this size.
            ctx.move(to: CGPoint(x: 12, y: 0))
            ctx.addLine(to: CGPoint(x: 1, y: -9))
            ctx.addLine(to: CGPoint(x: 1, y: -3.5))
            ctx.addLine(to: CGPoint(x: -12, y: -3.5))
            ctx.addLine(to: CGPoint(x: -12, y: 3.5))
            ctx.addLine(to: CGPoint(x: 1, y: 3.5))
            ctx.addLine(to: CGPoint(x: 1, y: 9))
            ctx.closePath()
            ctx.drawPath(using: .fillStroke)
        }
        arrow.contentsScale = scale
        arrow.bounds = CGRect(origin: .zero, size: box)
        arrow.isHidden = true
        focusText.isHidden = true

        // The crosshair: a ring with four ticks and a centre dot, dark underneath so it reads on anything.
        let cross = CGSize(width: 56, height: 56)
        crosshair.contents = render(cross) { ctx in
            ctx.translateBy(x: 28, y: 28)
            ctx.setLineCap(.round)
            for (color, width) in [(UIColor.black.withAlphaComponent(0.55), CGFloat(4.5)), (UIColor.white, CGFloat(2))] {
                ctx.setStrokeColor(color.cgColor)
                ctx.setLineWidth(width)
                ctx.strokeEllipse(in: CGRect(x: -14, y: -14, width: 28, height: 28))
                for k in 0..<4 {
                    let a = CGFloat(k) * .pi / 2
                    ctx.move(to: CGPoint(x: cos(a) * 14, y: sin(a) * 14))
                    ctx.addLine(to: CGPoint(x: cos(a) * 23, y: sin(a) * 23))
                }
                ctx.strokePath()
                ctx.setFillColor(color.cgColor)
                let r = width / 2 + 1
                ctx.fillEllipse(in: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r))
            }
        }
        crosshair.contentsScale = scale
        crosshair.bounds = CGRect(origin: .zero, size: cross)
        crosshair.isHidden = true

        // The aim mark: where a locked-in guess came out of the Earth.
        let label = NSAttributedString(string: "Your aim", attributes: [
            .font: UIFont.systemFont(ofSize: 13, weight: .bold), .foregroundColor: OverlayView.aimYellow])
        let ls = label.size()
        let mark = CGSize(width: ceil(max(ls.width, 28)) + 6, height: 30 + ceil(ls.height) + 4)
        aimAnchor = CGPoint(x: mark.width / 2, y: 14)
        setImage(aimMark, render(mark) { ctx in
            let c = aimAnchor
            for (color, width) in [(UIColor.black.withAlphaComponent(0.55), CGFloat(5)), (OverlayView.aimYellow, CGFloat(2.5))] {
                ctx.setStrokeColor(color.cgColor)
                ctx.setLineWidth(width)
                ctx.strokeEllipse(in: CGRect(x: c.x - 10, y: c.y - 10, width: 20, height: 20))
                ctx.setFillColor(color.cgColor)
                let r = width / 2 + 1
                ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            }
            OverlayView.drawOutlined(label, at: CGPoint(x: (mark.width - ls.width) / 2, y: 28))
        }, mark)
        aimMark.zPosition = 20
        aimMark.isHidden = true
    }

    // MARK: Per frame

    /// Move and fade the layers for this frame's camera. Called by the frame loop when something changed.
    func update() {
        let perfStart = CACurrentMediaTime()
        defer { PerfMonitor.shared.add(.overlay, CACurrentMediaTime() - perfStart) }
        guard let cam = camera, let model else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        reserved.removeAll(keepingCapacity: true)
        updateHorizon(cam)
        updateGuess(cam, model: model)
        updateSky(cam, model: model)
        updateStarNames(cam, model: model)

        guard model.directions.count == model.data.count, !model.directions.isEmpty else { return }
        if version != model.geometryVersion { reset(model: model) }

        // After a pause in updates (the phone was still), carry on as if one frame had passed.
        let now = CACurrentMediaTime()
        let elapsed = now - lastTime
        let step = Float(elapsed > 0.1 ? 1.0 / 60 : max(elapsed, 0)) / OverlayView.fadeTime
        lastTime = now

        let focus = model.shownFocus
        if focus != nil || model.hidesCities {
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
            let fade = min(1, (cityFade[l.index] ?? -OverlayView.appearDelay) + step)
            cityFade[l.index] = fade
            let selected = l.index == model.selected
            show(city: l.index, at: l.point, style: selected ? .selected : .normal,
                 opacity: LabelStyle.opacity(far: l.far) * (selected ? 1 : CGFloat(max(0, fade))), model: model)
        }
        // Cities that lost their place fade out where they are.
        for (i, a) in cityFade where !live.contains(i) {
            let na = a - step
            guard na > 0, i < model.directions.count, i != focus,
                  let p = cam.project(enu: model.directions[i]) else { cityFade[i] = nil; continue }
            cityFade[i] = na
            show(city: i, at: p, style: .normal, opacity: LabelStyle.opacity(far: model.far[i]) * CGFloat(na), model: model)
        }

        let focusOnScreen = updateFocus(cam, model: model, focus: focus)
        for i in Array(cityLayers.keys) where cityFade[i] == nil && i != focusOnScreen { removeCity(i) }

        if mapLabelAmount > 0.01 {
            updateMapLabels(cam, step: step)
        } else if !mapLayers.isEmpty || !mapFade.isEmpty {
            mapLayers.values.forEach { $0.removeFromSuperlayer() }
            mapLayers.removeAll(keepingCapacity: true)
            mapFade.removeAll(keepingCapacity: true)
            mapShown.removeAll(keepingCapacity: true)
        }
        isAnimating = cityFade.values.contains { $0 < 1 } || mapFade.values.contains { $0 < 1 }
    }

    /// The viewer moved or the data grew: distances and directions changed, so every sprite is stale.
    private func reset(model: AppModel) {
        version = model.geometryVersion
        texts.removeAll(keepingCapacity: true)
        cityLayers.values.forEach { $0.layer.removeFromSuperlayer() }
        cityLayers.removeAll(keepingCapacity: true)
        mapLayers.values.forEach { $0.removeFromSuperlayer() }
        mapLayers.removeAll(keepingCapacity: true)
        focusTextIndex = nil
        mapLabels = model.localFrame.map { buildMapLabels(model: model, frame: $0) } ?? []
    }

    /// The horizon is a plane through the eye, so on screen it is a straight line: one thin layer, rotated.
    private func updateHorizon(_ cam: ViewCamera) {
        let u = cam.upInDevice
        // A screen point (X, Y) from the centre looks along (X/f, -Y/f, -1); the horizon is where that is level.
        let n = SIMD2<Float>(u.x, -u.y)
        let n2 = simd_length_squared(n)
        let reach = Float(hypot(bounds.width, bounds.height))
        if n2 > 1e-6, abs(u.z * cam.focal) / n2.squareRoot() < reach {
            let p = n * (u.z * cam.focal / n2)
            horizon.isHidden = false
            horizon.position = CGPoint(x: CGFloat(cam.cx + p.x), y: CGFloat(cam.cy + p.y))
            horizon.transform = CATransform3DMakeRotation(CGFloat(atan2(u.x, u.y)), 0, 0, 1)
        } else {
            horizon.isHidden = true
        }

        for l in letters {
            if let p = cam.project(enu: l.dir), bounds.insetBy(dx: -20, dy: -20).contains(p) {
                l.layer.isHidden = false
                place(l.layer, CGPoint(x: p.x - l.size.width / 2, y: p.y - l.size.height - 1))
            } else {
                l.layer.isHidden = true
            }
        }
        if let z = cam.project(enu: SIMD3(0, 0, 1)), bounds.insetBy(dx: -10, dy: -10).contains(z) {
            zenith.isHidden = false
            place(zenith, CGPoint(x: z.x - 9, y: z.y - 9))
        } else {
            zenith.isHidden = true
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
    private func updateMapLabels(_ cam: ViewCamera, step: Float) {
        let items = mapLabels
        func origin(_ item: MapLabel, _ p: CGPoint) -> CGPoint {
            item.beside ? CGPoint(x: p.x + 12, y: p.y - item.size.height / 2)
                        : CGPoint(x: p.x - item.size.width / 2, y: p.y - item.size.height / 2)
        }
        func show(_ i: Int, at o: CGPoint, fade: Float) {
            let l: CALayer
            if let existing = mapLayers[i] {
                l = existing
            } else {
                l = CALayer()
                let (image, size) = textSprite(items[i].text, stroke: items[i].stroke)
                setImage(l, image, size)
                mapRoot.addSublayer(l)
                mapLayers[i] = l
            }
            place(l, CGPoint(x: o.x - 3, y: o.y - 3))
            l.opacity = max(0, fade) * Float(mapLabelAmount)
        }

        // Names are decided a little off screen so they are already settled when they slide in.
        let screen = bounds.insetBy(dx: -90, dy: -20)
        var taken = layout.placed.map { $0.box } + reserved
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
            show(i, at: o, fade: a)
        }
        for (i, a) in mapFade where !shown.contains(i) {
            let na = a - step
            guard na > 0, i < items.count, let p = cam.project(enu: items[i].dir) else { mapFade[i] = nil; continue }
            mapFade[i] = na
            show(i, at: origin(items[i], p), fade: na)
        }
        for i in Array(mapLayers.keys) where mapFade[i] == nil {
            mapLayers.removeValue(forKey: i)?.removeFromSuperlayer()
        }
        mapShown = shown
    }

    // MARK: Sky

    /// Disc radius in points. Not to scale: the real Sun and Moon would be about 5 pt across.
    private static func skyRadius(_ body: SkyBody) -> CGFloat {
        switch body {
        case .sun: return 13
        case .moon: return 12
        case .jupiter: return 8
        case .saturn: return 7
        case .venus: return 6
        case .mercury: return 4
        default: return 5
        }
    }

    /// A body as a small painting, centred in a square sprite: a shaded ball with the markings it is
    /// known by. The Moon is drawn with its lit side to the right and turned on screen to face the Sun.
    private func skyDisc(_ body: SkyBody, lit: Double) -> (CGImage?, CGSize) {
        let r = OverlayView.skyRadius(body)
        let half: CGFloat
        switch body {
        case .sun: half = r * 3
        case .saturn: half = r * 2.5 + 4
        default: half = r + 8
        }
        let size = CGSize(width: half * 2, height: half * 2)
        let disc = CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)
        let space = CGColorSpaceCreateDeviceRGB()

        let image = render(size) { ctx in
            ctx.translateBy(x: half, y: half)

            func radial(_ stops: [(UIColor, CGFloat)], centre: CGPoint = .zero, from: CGFloat, to: CGFloat) {
                guard let g = CGGradient(colorsSpace: space, colors: stops.map { $0.0.cgColor } as CFArray,
                                         locations: stops.map { $0.1 }) else { return }
                ctx.drawRadialGradient(g, startCenter: centre, startRadius: from, endCenter: centre, endRadius: to,
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            /// Light around a body, fading to nothing.
            func glow(_ color: UIColor, alpha: CGFloat, to radius: CGFloat) {
                ctx.saveGState()
                ctx.addEllipse(in: CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius))
                ctx.clip()
                radial([(color.withAlphaComponent(alpha), 0), (color.withAlphaComponent(0), 1)], from: r * 0.9, to: radius)
                ctx.restoreGState()
            }
            /// A soft dark edge, so the body stands out against a bright camera picture.
            func shadow() {
                ctx.saveGState()
                ctx.setShadow(offset: .zero, blur: 4, color: UIColor.black.withAlphaComponent(0.7).cgColor)
                ctx.setFillColor(UIColor.black.withAlphaComponent(0.5).cgColor)
                ctx.fillEllipse(in: disc)
                ctx.restoreGState()
            }
            /// A ball lit from the upper left, with `markings` painted on its surface, darkening toward the limb.
            func ball(_ light: UIColor, _ dark: UIColor, markings: () -> Void = {}) {
                shadow()
                ctx.saveGState()
                ctx.addEllipse(in: disc)
                ctx.clip()
                radial([(light, 0), (dark, 1)], centre: CGPoint(x: -0.35 * r, y: -0.4 * r), from: 0, to: 1.9 * r)
                markings()
                radial([(UIColor.black.withAlphaComponent(0), 0), (UIColor.black.withAlphaComponent(0.38), 1)], from: 0.55 * r, to: r)
                ctx.restoreGState()
            }
            /// An ellipse on the surface, in units of the radius.
            func patch(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: UIColor) {
                ctx.setFillColor(color.cgColor)
                ctx.fillEllipse(in: CGRect(x: x * r, y: y * r, width: w * r, height: h * r))
            }
            /// A cloud band across the whole ball, in units of the radius.
            func band(_ y: CGFloat, _ h: CGFloat, _ color: UIColor) {
                ctx.setFillColor(color.cgColor)
                ctx.fill(CGRect(x: -r, y: y * r, width: 2 * r, height: h * r))
            }

            switch body {
            case .sun:
                glow(UIColor(hex: 0xffb347), alpha: 0.5, to: half)
                glow(UIColor(hex: 0xfff3c4), alpha: 0.75, to: r * 1.7)
                ctx.addEllipse(in: disc)
                ctx.clip()
                radial([(UIColor(hex: 0xfffdf0), 0), (UIColor(hex: 0xffe680), 0.6), (UIColor(hex: 0xffb92e), 1)], from: 0, to: r)

            case .moon:
                glow(UIColor(hex: 0xdfe8ff), alpha: 0.1 + 0.3 * CGFloat(lit), to: half)
                ball(UIColor(hex: 0xf7f4ec), UIColor(hex: 0xb9b3a6)) {
                    // The seas, roughly where they are on the near side.
                    let sea = UIColor(hex: 0x6a6763).withAlphaComponent(0.3)
                    patch(-0.62, -0.55, 0.62, 0.55, sea)
                    patch(-0.05, -0.38, 0.5, 0.45, sea)
                    patch(-0.42, 0.05, 0.55, 0.4, sea)
                    patch(0.22, 0.2, 0.36, 0.32, sea)
                    // The unlit part: the left-hand limb, closed by the terminator, which is half an ellipse
                    // bulging toward the dark side past half moon and toward the lit side before it.
                    // It is not quite black, as the Earth lights it a little.
                    let bulge = r * CGFloat(1 - 2 * lit) * 4 / 3
                    ctx.move(to: CGPoint(x: 0, y: -r))
                    ctx.addArc(center: .zero, radius: r + 1, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: true)
                    ctx.addCurve(to: CGPoint(x: 0, y: -r), control1: CGPoint(x: bulge, y: r), control2: CGPoint(x: bulge, y: -r))
                    ctx.setFillColor(UIColor(hex: 0x0c111c).withAlphaComponent(0.88).cgColor)
                    ctx.fillPath()
                }

            case .mercury:
                ball(UIColor(hex: 0xd2ccc4), UIColor(hex: 0x77716a)) {
                    let crater = UIColor.black.withAlphaComponent(0.22)
                    patch(-0.5, -0.3, 0.4, 0.4, crater)
                    patch(0.1, 0.15, 0.45, 0.45, crater)
                }

            case .venus:
                glow(UIColor(hex: 0xfff1c2), alpha: 0.4, to: half)
                ball(UIColor(hex: 0xfffaea), UIColor(hex: 0xd6b26e)) {
                    band(-0.35, 0.22, UIColor.white.withAlphaComponent(0.28))
                    band(0.25, 0.2, UIColor(hex: 0xc89b55).withAlphaComponent(0.25))
                }

            case .mars:
                ball(UIColor(hex: 0xffa273), UIColor(hex: 0xa3411f)) {
                    let dusk = UIColor(hex: 0x6e2616).withAlphaComponent(0.4)
                    patch(-0.6, -0.15, 0.8, 0.45, dusk)
                    patch(0.1, 0.25, 0.6, 0.35, dusk)
                    patch(-0.4, -1.12, 0.8, 0.42, UIColor.white.withAlphaComponent(0.9))   // the polar cap
                }

            case .jupiter:
                ball(UIColor(hex: 0xf6e6cf), UIColor(hex: 0xb58d63)) {
                    let belt = UIColor(hex: 0xa9683f).withAlphaComponent(0.6)
                    band(-0.62, 0.2, belt.withAlphaComponent(0.35))
                    band(-0.3, 0.24, belt)
                    band(0.18, 0.26, belt)
                    band(0.62, 0.16, belt.withAlphaComponent(0.35))
                    patch(0.1, 0.16, 0.46, 0.3, UIColor(hex: 0xc9502f).withAlphaComponent(0.9))   // the Great Red Spot
                }

            case .saturn:
                // The rings go round the back, then the ball, then round the front.
                let tilt = CGAffineTransform(rotationAngle: -0.35).scaledBy(x: 1, y: 0.3)
                func rings(front: Bool) {
                    for (radius, width, color) in [(2.05 * r, 0.5 * r, UIColor(hex: 0xe3d2a4).withAlphaComponent(0.95)),
                                                   (2.12 * r, 0.07 * r, UIColor(hex: 0x4a3f2a).withAlphaComponent(0.55)),
                                                   (1.55 * r, 0.22 * r, UIColor(hex: 0xb7a67c).withAlphaComponent(0.8))] {
                        let path = CGMutablePath()
                        path.addArc(center: .zero, radius: radius, startAngle: front ? 0 : .pi, endAngle: front ? .pi : 2 * .pi,
                                    clockwise: false, transform: tilt)
                        ctx.addPath(path)
                        ctx.setStrokeColor(color.cgColor)
                        ctx.setLineWidth(width)
                        ctx.strokePath()
                    }
                }
                rings(front: false)
                ball(UIColor(hex: 0xf7e9c0), UIColor(hex: 0xb4955a)) {
                    band(-0.3, 0.2, UIColor(hex: 0xb08c55).withAlphaComponent(0.35))
                    band(0.2, 0.22, UIColor(hex: 0xb08c55).withAlphaComponent(0.3))
                }
                rings(front: true)

            case .uranus:
                ball(UIColor(hex: 0xd6f8f8), UIColor(hex: 0x58aeb8))

            case .neptune:
                ball(UIColor(hex: 0x9dbdff), UIColor(hex: 0x2947ad)) {
                    band(-0.2, 0.18, UIColor.white.withAlphaComponent(0.18))
                    patch(-0.1, 0.2, 0.5, 0.3, UIColor(hex: 0x16296e).withAlphaComponent(0.5))
                }
            }
        }
        return (image, size)
    }

    /// The Sun, Moon and planets where they really are: in the sky, or through the ground beneath it.
    private func updateSky(_ cam: ViewCamera, model: AppModel) {
        var seen = Set<SkyBody>()
        // During a round the screen is bare but for the crosshair.
        let marks = model.hidesCities ? [] : model.sky
        let sun = model.sky.first { $0.body == .sun }?.direction
        for (body, direction) in marks {
            guard let p = cam.project(enu: direction), bounds.insetBy(dx: -30, dy: -30).contains(p) else { continue }
            seen.insert(body)
            if skyLayers[body] == nil {
                let disc = CALayer(), name = CALayer()
                let text = NSAttributedString(string: body.name, attributes: [
                    .font: UIFont.systemFont(ofSize: body.isPlanet ? 11 : 13, weight: .semibold),
                    .foregroundColor: UIColor(white: 1, alpha: body.isPlanet ? 0.85 : 1)])
                let (image, size) = textSprite(text)
                setImage(name, image, size)
                skyRoot.addSublayer(disc)
                skyRoot.addSublayer(name)
                skyLayers[body] = (disc, name)
                if body == .moon { moonDrawnFor = -1 }
            }
            guard let layers = skyLayers[body] else { continue }
            if layers.disc.contents == nil || (body == .moon && abs(model.moonLitFraction - moonDrawnFor) > 0.02) {
                let (image, size) = skyDisc(body, lit: model.moonLitFraction)
                setImage(layers.disc, image, size)
                layers.disc.anchorPoint = CGPoint(x: 0.5, y: 0.5)
                if body == .moon { moonDrawnFor = model.moonLitFraction }
            }
            layers.disc.position = p
            if body == .moon, let sun {
                // Turn the lit side toward the Sun: the way to it across the sky, as it lies on screen.
                let m = cam.toDevice(direction), s = cam.toDevice(sun)
                let toward = s - simd_dot(s, m) * m
                layers.disc.transform = CATransform3DMakeRotation(CGFloat(atan2(-toward.y, toward.x)), 0, 0, 1)
            }
            let r = OverlayView.skyRadius(body), size = layers.name.bounds.size
            let origin = CGPoint(x: p.x - size.width / 2, y: p.y + r + (body == .sun ? 4 : 1))
            place(layers.name, origin)
            // A little fainter when it is on the far side of the ground.
            let opacity: Float = direction.z < 0 ? 0.7 : 1
            layers.disc.opacity = opacity
            layers.name.opacity = opacity
            reserved.append(CGRect(x: p.x - r - 2, y: p.y - r - 2, width: 2 * r + 4, height: 2 * r + 4))
            reserved.append(CGRect(origin: origin, size: size))
        }
        for (body, layers) in skyLayers where !seen.contains(body) {
            layers.disc.removeFromSuperlayer()
            layers.name.removeFromSuperlayer()
            skyLayers[body] = nil
        }
    }

    /// Names for the brightest stars and for the constellations, above the horizon only, like the figures.
    /// A name that would sit on another mark is left out; the stars' own come first.
    private func updateStarNames(_ cam: ViewCamera, model: AppModel) {
        var seen = Set<Int>()
        if let toLocal = model.starsToLocal, !model.hidesCities {
            let toDevice = cam.enuToDevice * toLocal
            let up = cam.upInDevice
            let screen = bounds.insetBy(dx: -40, dy: -12)
            for (i, label) in model.stars.labels.enumerated() {
                let d = toDevice * label.unit
                guard simd_dot(d, up) > 0.02, let p = cam.project(device: d), screen.contains(p) else { continue }
                let layer: CALayer
                if let existing = starNameLayers[i] {
                    layer = existing
                } else {
                    let text = label.isStar
                        ? NSAttributedString(string: label.name, attributes: [
                            .font: UIFont.systemFont(ofSize: 11, weight: .medium),
                            .foregroundColor: UIColor(white: 1, alpha: 0.8)])
                        : NSAttributedString(string: label.name.uppercased(), attributes: [
                            .font: UIFont.systemFont(ofSize: 10, weight: .semibold), .kern: 1.4,
                            .foregroundColor: UIColor(red: 0.70, green: 0.80, blue: 1, alpha: 0.62)])
                    layer = CALayer()
                    let (image, size) = textSprite(text)
                    setImage(layer, image, size)
                }
                // A star's name sits beside it; a constellation's is centred on its figure.
                let size = layer.bounds.size
                let origin = label.isStar ? CGPoint(x: p.x + 4, y: p.y - size.height / 2)
                                          : CGPoint(x: p.x - size.width / 2, y: p.y - size.height / 2)
                let box = CGRect(origin: origin, size: size).insetBy(dx: 1, dy: 2)
                if reserved.contains(where: { $0.intersects(box) }) { continue }
                reserved.append(box)
                seen.insert(i)
                if starNameLayers[i] == nil {
                    skyRoot.addSublayer(layer)
                    starNameLayers[i] = layer
                }
                place(layer, origin)
            }
        }
        for (i, layer) in starNameLayers where !seen.contains(i) {
            layer.removeFromSuperlayer()
            starNameLayers[i] = nil
        }
    }

    // MARK: Guessing game

    /// While aiming, a crosshair in the middle of the screen; after the guess, a mark where it landed.
    private func updateGuess(_ cam: ViewCamera, model: AppModel) {
        crosshair.isHidden = true
        aimMark.isHidden = true
        switch model.guess {
        case .aiming:
            crosshair.isHidden = false
            crosshair.position = CGPoint(x: CGFloat(cam.cx), y: CGFloat(cam.cy))
            crosshair.opacity = model.aimBelowHorizon ? 1 : 0.35
        case .revealed(let result):
            guard let frame = model.localFrame,
                  let p = cam.project(enu: SIMD3<Float>(frame.direction(to: result.point))),
                  bounds.insetBy(dx: -40, dy: -40).contains(p) else { return }
            aimMark.isHidden = false
            place(aimMark, CGPoint(x: p.x - aimAnchor.x, y: p.y - aimAnchor.y))
            reserved.append(aimMark.frame)
        default:
            break
        }
    }

    // MARK: Focus

    /// Shows the focused city, or an arrow on the screen edge pointing the way to turn.
    /// Returns the city's index when it is on screen (its sprite is in use).
    private func updateFocus(_ cam: ViewCamera, model: AppModel, focus: Int?) -> Int? {
        guard let index = focus, index < model.directions.count else {
            arrow.isHidden = true
            focusText.isHidden = true
            return nil
        }
        let d = cam.toDevice(model.directions[index])
        if let p = cam.project(device: d), bounds.insetBy(dx: 24, dy: 60).contains(p) {
            arrow.isHidden = true
            focusText.isHidden = true
            show(city: index, at: p, style: .focus, opacity: LabelStyle.opacity(far: model.far[index]), model: model)
            reserved.append(CGRect(x: p.x - 16, y: p.y - 16, width: 32, height: 32))
            reserved.append(LabelStyle.box(at: p, nameWidth: text(for: index, model: model).nameWidth))
            return index
        }

        var v = CGVector(dx: CGFloat(d.x), dy: CGFloat(-d.y))
        let len = hypot(v.dx, v.dy)
        if len < 1e-4 { v = CGVector(dx: 0, dy: 1) } else { v.dx /= len; v.dy /= len }
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        // Keep the arrow clear of the top buttons and of the city card and tab bar at the bottom.
        let edge = bounds.inset(by: UIEdgeInsets(top: 110, left: 28, bottom: 250, right: 28))
        let tx = v.dx == 0 ? CGFloat.infinity : (v.dx > 0 ? edge.maxX - c.x : edge.minX - c.x) / v.dx
        let ty = v.dy == 0 ? CGFloat.infinity : (v.dy > 0 ? edge.maxY - c.y : edge.minY - c.y) / v.dy
        let t = min(tx, ty)
        let tip = CGPoint(x: c.x + v.dx * t, y: c.y + v.dy * t)

        arrow.isHidden = false
        arrow.position = tip
        arrow.transform = CATransform3DMakeRotation(atan2(v.dy, v.dx), 0, 0, 1)

        if focusTextIndex != index {
            let name = NSAttributedString(string: model.data.names[index], attributes: [
                .font: UIFont.systemFont(ofSize: 16, weight: .bold), .foregroundColor: OverlayView.focusCyan])
            let dist = NSAttributedString(string: model.distanceText(index), attributes: [
                .font: UIFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: UIColor(white: 0.88, alpha: 1)])
            let ns = name.size(), ds = dist.size()
            let size = CGSize(width: ceil(max(ns.width, ds.width)) + 6, height: ceil(ns.height + ds.height) + 4)
            setImage(focusText, render(size) { _ in
                OverlayView.drawOutlined(name, at: CGPoint(x: 3, y: 3))
                OverlayView.drawOutlined(dist, at: CGPoint(x: 3, y: 3 + ns.height - 2))
            }, size)
            focusTextIndex = index
        }
        // Put the text on the inward side of the arrow.
        let w = focusText.bounds.width - 6, h = focusText.bounds.height - 6
        var origin = CGPoint(x: tip.x - v.dx * 26 - (v.dx > 0.3 ? w : v.dx < -0.3 ? 0 : w / 2),
                             y: tip.y - v.dy * 26 - (v.dy > 0.3 ? h : v.dy < -0.3 ? 0 : h / 2))
        origin.x = min(max(origin.x, 8), bounds.width - w - 8)
        focusText.isHidden = false
        place(focusText, CGPoint(x: origin.x - 3, y: origin.y - 3))
        reserved.append(CGRect(x: tip.x - 14, y: tip.y - 14, width: 28, height: 28))
        reserved.append(CGRect(x: origin.x, y: origin.y, width: w, height: h))
        return nil
    }
}
