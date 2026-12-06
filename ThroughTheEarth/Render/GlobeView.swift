import MetalKit
import simd

/// The globe seen from inside: land, lakes, borders, the polar axis and the core, drawn on the GPU.
///
/// Every vertex is a direction from the viewer through the rock. Polygons are clipped in 3D against the
/// four sides of the view and projected on the CPU (cheap); clipping in 2D afterwards does not work from
/// inside a sphere. The GPU then fills them:
///
/// - Fills use the stencil buffer for even-odd filling: each polygon is drawn as a fan of triangles that
///   flips the stencil, then one screen-covering triangle colours the pixels left set. No triangulation needed.
/// - Lines are drawn as thin quads into the stencil, then coloured the same way, so joints never double up.
/// - The distance fade is computed per pixel in the fragment shader.
///
/// The view is transparent wherever there is no map, so the camera shows through.
final class GlobeView: MTKView {
    var camera: ViewCamera?
    /// How present the filled map (ocean, land, borders, axis) is, 0...1.
    var fill: CGFloat = 1
    /// How present the coastlines are, 0...1. The two are animated to crossfade between map modes.
    var lines: CGFloat = 1

    private var geometry: GlobeGeometry?
    private var stars = StarData()
    /// Turns a star's catalogue direction into east, north, up; nil when no stars are drawn.
    private var starsToLocal: simd_float3x3?

    // MARK: Colours

    static let ocean = UIColor(red: 0.09, green: 0.30, blue: 0.52, alpha: 0.34)
    static let land = UIColor(red: 0.45, green: 0.66, blue: 0.40, alpha: 0.46)
    static let coast = UIColor(white: 1, alpha: 0.6)
    static let border = UIColor(white: 1, alpha: 0.3)
    static let axis = UIColor(white: 1, alpha: 0.55)
    static let core = UIColor(red: 1, green: 0.55, blue: 0.30, alpha: 1)
    static let constellation = UIColor(red: 0.62, green: 0.74, blue: 1, alpha: 0.34)
    /// Star colours from blue-white through white and yellow to orange.
    static let starTints = [UIColor(hex: 0xc4d8ff), UIColor(white: 1, alpha: 1), UIColor(hex: 0xfff1d0), UIColor(hex: 0xffc994)]

    // MARK: Metal state

    private struct Uniforms {
        var color = SIMD4<Float>(repeating: 0)
        var view = SIMD4<Float>(repeating: 0)
        var up = SIMD4<Float>(repeating: 0)
        var size = SIMD4<Float>(repeating: 0)
    }

    private var queue: MTLCommandQueue?
    private var stencilPipeline: MTLRenderPipelineState?
    private var coverPipeline: MTLRenderPipelineState?
    private var directPipeline: MTLRenderPipelineState?
    private var flipStencil: MTLDepthStencilState?
    private var markStencil: MTLDepthStencilState?
    private var whereMarked: MTLDepthStencilState?
    private var ignoreStencil: MTLDepthStencilState?
    /// Vertex buffers are rotated so a frame still being drawn is never overwritten.
    private var buffers: [MTLBuffer?] = [nil, nil, nil]
    private var bufferIndex = 0
    private var verts: [SIMD2<Float>] = []

    init() {
        super.init(frame: .zero, device: MTLCreateSystemDefaultDevice())
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        // Drawn on demand by the frame loop, in step with the label layers.
        isPaused = true
        enableSetNeedsDisplay = false
        colorPixelFormat = .bgra8Unorm
        depthStencilPixelFormat = .stencil8
        sampleCount = 4
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        clearStencil = 0
        framebufferOnly = true
        // 2x with 4x multisampling: smooth edges at a third fewer pixels than native 3x.
        contentScaleFactor = min(UIScreen.main.scale, 2)
        (layer as? CAMetalLayer)?.presentsWithTransaction = true
        (layer as? CAMetalLayer)?.isOpaque = false
        buildPipelines()
    }

    required init(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        contentScaleFactor = min(UIScreen.main.scale, 2)
    }

    func setGlobe(_ globe: GlobeData, frame: LocalFrame?, version: Int) {
        guard let frame else { geometry = nil; return }
        if geometry?.version == version { return }
        geometry = GlobeGeometry(globe: globe, frame: frame, version: version)
    }

    func setStars(_ stars: StarData, toLocal: simd_float3x3?) {
        if self.stars.stars.count != stars.stars.count { self.stars = stars }
        starsToLocal = toLocal
    }

    private func buildPipelines() {
        guard let device, let library = device.makeDefaultLibrary() else { return }
        queue = device.makeCommandQueue()

        func pipeline(vertex: String, fragment: String, writesColour: Bool) -> MTLRenderPipelineState? {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: vertex)
            d.fragmentFunction = library.makeFunction(name: fragment)
            d.rasterSampleCount = sampleCount
            d.stencilAttachmentPixelFormat = depthStencilPixelFormat
            let c = d.colorAttachments[0]!
            c.pixelFormat = colorPixelFormat
            if writesColour {
                // Premultiplied source-over, as Core Graphics does.
                c.isBlendingEnabled = true
                c.sourceRGBBlendFactor = .one
                c.sourceAlphaBlendFactor = .one
                c.destinationRGBBlendFactor = .oneMinusSourceAlpha
                c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            } else {
                c.writeMask = []
            }
            return try? device.makeRenderPipelineState(descriptor: d)
        }
        stencilPipeline = pipeline(vertex: "screen_vertex", fragment: "no_colour", writesColour: false)
        coverPipeline = pipeline(vertex: "cover_vertex", fragment: "shade", writesColour: true)
        directPipeline = pipeline(vertex: "screen_vertex", fragment: "shade", writesColour: true)

        func stencil(compare: MTLCompareFunction, pass: MTLStencilOperation) -> MTLDepthStencilState? {
            let s = MTLStencilDescriptor()
            s.stencilCompareFunction = compare
            s.depthStencilPassOperation = pass
            let d = MTLDepthStencilDescriptor()
            d.frontFaceStencil = s
            d.backFaceStencil = s
            return device.makeDepthStencilState(descriptor: d)
        }
        flipStencil = stencil(compare: .always, pass: .invert)      // even-odd fill
        markStencil = stencil(compare: .always, pass: .replace)     // lines
        whereMarked = stencil(compare: .notEqual, pass: .zero)      // colour marked pixels and clear the mark
        ignoreStencil = stencil(compare: .always, pass: .keep)
    }

    // MARK: Drawing

    /// Draw this frame's map. Called by the frame loop when something changed.
    func render() { draw() }

    override func draw(_ rect: CGRect) {
        let perfStart = CACurrentMediaTime()
        defer { PerfMonitor.shared.add(.globe, CACurrentMediaTime() - perfStart) }
        guard let queue, let stencilPipeline, let coverPipeline, let directPipeline,
              let flipStencil, let markStencil, let whereMarked, let ignoreStencil,
              bounds.width > 0,
              let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
              let commands = queue.makeCommandBuffer(),
              let enc = commands.makeRenderCommandEncoder(descriptor: pass) else { return }

        let fillAmount = Float(fill), lineAmount = Float(lines)
        if let cam = camera, let g = geometry, fillAmount > 0.01 || lineAmount > 0.01 || starsToLocal != nil {
            let shapes = build(cam: cam, g: g, fill: fillAmount, lines: lineAmount)
            if let buffer = upload() {
                var u = Uniforms()
                u.view = SIMD4(cam.cx, cam.cy, cam.focal, Float(drawableSize.width / bounds.width))
                u.up = SIMD4(cam.upInDevice, 0)
                u.size = SIMD4(Float(bounds.width), Float(bounds.height), 0, 0)
                enc.setVertexBuffer(buffer, offset: 0, index: 0)
                enc.setCullMode(.none)

                /// `horizon`: 0 draws everywhere, 1 only below the horizon, 2 only above it.
                func send(_ color: UIColor, alpha: Float, horizon: Float = 0) {
                    var r: CGFloat = 0, gr: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                    color.getRed(&r, green: &gr, blue: &b, alpha: &a)
                    let pa = Float(a) * alpha
                    u.color = SIMD4(Float(r) * pa, Float(gr) * pa, Float(b) * pa, pa)
                    u.up.w = horizon
                    enc.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
                    enc.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
                }
                func cover(_ color: UIColor, alpha: Float, test: MTLDepthStencilState, horizon: Float = 0) {
                    send(color, alpha: alpha, horizon: horizon)
                    enc.setRenderPipelineState(coverPipeline)
                    enc.setDepthStencilState(test)
                    enc.setStencilReferenceValue(0)
                    enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                }
                /// Mark the shapes in the stencil, then colour the marked pixels once.
                func paint(_ range: Range<Int>, how: MTLDepthStencilState, _ color: UIColor, alpha: Float, horizon: Float = 0) {
                    guard !range.isEmpty, alpha > 0.004 else { return }
                    send(color, alpha: alpha, horizon: horizon)
                    enc.setRenderPipelineState(stencilPipeline)
                    enc.setDepthStencilState(how)
                    enc.setStencilReferenceValue(1)
                    enc.drawPrimitives(type: .triangle, vertexStart: range.lowerBound, vertexCount: range.count)
                    cover(color, alpha: alpha, test: whereMarked, horizon: horizon)
                }
                func direct(_ range: Range<Int>, _ color: UIColor, alpha: Float) {
                    guard !range.isEmpty, alpha > 0.004 else { return }
                    send(color, alpha: alpha)
                    enc.setRenderPipelineState(directPipeline)
                    enc.setDepthStencilState(ignoreStencil)
                    enc.drawPrimitives(type: .triangle, vertexStart: range.lowerBound, vertexCount: range.count)
                }

                // The stars go down first, so the map lies over the ones beneath the ground. The figures
                // and names stop at the horizon; under it they would tangle with coasts and borders.
                paint(shapes.constellations, how: markStencil, GlobeView.constellation, alpha: 1, horizon: 2)
                for (range, group) in shapes.stars {
                    direct(range, GlobeView.starTints[group.tint], alpha: group.alpha)
                }
                if fillAmount > 0.01 {
                    // Ocean everywhere below the horizon, then land over it.
                    cover(GlobeView.ocean, alpha: fillAmount, test: ignoreStencil, horizon: 1)
                    paint(shapes.land, how: flipStencil, GlobeView.land, alpha: fillAmount)
                }
                paint(shapes.coast, how: markStencil, GlobeView.coast, alpha: lineAmount)
                if fillAmount > 0.01 {
                    paint(shapes.lakeShores, how: markStencil, GlobeView.coast, alpha: fillAmount)
                    paint(shapes.borders, how: markStencil, GlobeView.border, alpha: fillAmount)
                    paint(shapes.axis, how: markStencil, GlobeView.axis, alpha: fillAmount)
                    direct(shapes.poles, UIColor(white: 1, alpha: 0.8), alpha: fillAmount)
                    direct(shapes.core, GlobeView.core, alpha: fillAmount)
                }
            }
        }

        enc.endEncoding()
        // Present inside the current Core Animation transaction, so the map and the label layers
        // that were moved this frame reach the screen together.
        commands.commit()
        commands.waitUntilScheduled()
        drawable.present()
    }

    private func upload() -> MTLBuffer? {
        guard let device, !verts.isEmpty else { return nil }
        bufferIndex = (bufferIndex + 1) % buffers.count
        let bytes = verts.count * MemoryLayout<SIMD2<Float>>.stride
        if (buffers[bufferIndex]?.length ?? 0) < bytes {
            buffers[bufferIndex] = device.makeBuffer(length: max(bytes * 3 / 2, 1 << 16), options: .storageModeShared)
        }
        guard let buffer = buffers[bufferIndex] else { return nil }
        verts.withUnsafeBytes { buffer.contents().copyMemory(from: $0.baseAddress!, byteCount: bytes) }
        return buffer
    }

    // MARK: Geometry for one frame

    private struct Shapes {
        var land = 0..<0, coast = 0..<0, lakeShores = 0..<0, borders = 0..<0, axis = 0..<0, poles = 0..<0, core = 0..<0
        var constellations = 0..<0
        var stars: [(Range<Int>, StarData.Group)] = []
    }

    /// Clip and project everything for this camera into `verts`, as triangles in screen points.
    private func build(cam: ViewCamera, g: GlobeGeometry, fill: Float, lines: Float) -> Shapes {
        verts.removeAll(keepingCapacity: true)
        var shapes = Shapes()
        let planes = cam.frustumPlanes(margin: 6)
        let m = cam.enuToDevice

        @inline(__always) func project(_ d: SIMD3<Float>) -> SIMD2<Float> {
            let s = cam.focal / max(-d.z, 1e-6)
            return SIMD2(cam.cx + d.x * s, cam.cy - d.y * s)
        }
        /// A polygon as a fan of triangles from its first corner. Drawn with the stencil flipping,
        /// overlapping triangles cancel in pairs, which is exactly even-odd filling.
        func fan(_ ring: [SIMD3<Float>]) {
            guard ring.count >= 3 else { return }
            let p0 = project(ring[0])
            var prev = project(ring[1])
            for i in 2..<ring.count {
                let cur = project(ring[i])
                verts.append(p0); verts.append(prev); verts.append(cur)
                prev = cur
            }
        }
        func fillRing(_ ring: [SIMD3<Float>]) { fan(Clip.polygon(ring.map { m * $0 }, planes: planes)) }
        /// A line segment as a thin quad, slightly long at each end so joints close.
        func quad(_ a: SIMD2<Float>, _ b: SIMD2<Float>, width: Float) {
            let d = b - a
            let len = simd_length(d)
            guard len > 1e-4 else { return }
            let t = d / len * (width / 2)
            let n = SIMD2(-t.y, t.x)
            let a0 = a - t - n, a1 = a - t + n, b0 = b + t - n, b1 = b + t + n
            verts.append(a0); verts.append(a1); verts.append(b0)
            verts.append(a1); verts.append(b1); verts.append(b0)
        }
        func stroke<C: Collection>(_ pts: C, from start: SIMD3<Float>, width: Float) where C.Element == SIMD3<Float> {
            var a = m * start
            for v in pts {
                let b = m * v
                if let (c0, c1, _, _) = Clip.segment(a, b, planes: planes) { quad(project(c0), project(c1), width: width) }
                a = b
            }
        }
        /// A closed ring: start from its last vertex so the closing edge is drawn too.
        func strokeRing(_ ring: [SIMD3<Float>], width: Float) {
            if let last = ring.last { stroke(ring, from: last, width: width) }
        }
        func disc(_ c: SIMD2<Float>, radius: Float, inner: Float = 0, sides n: Int = 24) {
            for k in 0..<n {
                let a0 = Float(k) / Float(n) * 2 * .pi, a1 = Float(k + 1) / Float(n) * 2 * .pi
                let d0 = SIMD2(cos(a0), sin(a0)), d1 = SIMD2(cos(a1), sin(a1))
                if inner > 0 {
                    verts.append(c + d0 * inner); verts.append(c + d0 * radius); verts.append(c + d1 * radius)
                    verts.append(c + d0 * inner); verts.append(c + d1 * radius); verts.append(c + d1 * inner)
                } else {
                    verts.append(c); verts.append(c + d0 * radius); verts.append(c + d1 * radius)
                }
            }
        }
        func range(_ body: () -> Void) -> Range<Int> {
            let start = verts.count
            body()
            return start..<verts.count
        }
        func onScreen(_ enu: SIMD3<Float>, margin: CGFloat) -> SIMD2<Float>? {
            guard let p = cam.project(enu: enu), bounds.insetBy(dx: -margin, dy: -margin).contains(p) else { return nil }
            return SIMD2(Float(p.x), Float(p.y))
        }

        if let toLocal = starsToLocal {
            // Stars keep their places against each other, so one matrix carries them all to the screen.
            let toDevice = m * toLocal
            shapes.constellations = range {
                for line in stars.lines {
                    guard var a = line.first.map({ toDevice * $0 }) else { continue }
                    for v in line.dropFirst() {
                        let b = toDevice * v
                        if let (c0, c1, _, _) = Clip.segment(a, b, planes: planes) { quad(project(c0), project(c1), width: 0.8) }
                        a = b
                    }
                }
            }
            let reach = SIMD2(Float(bounds.width), Float(bounds.height)) + 4
            stars.stars.withUnsafeBufferPointer { units in
                for group in stars.groups {
                    let r = range {
                        for i in group.stars {
                            let d = toDevice * units[i]
                            guard d.z < -1e-3 else { continue }
                            let p = project(d)
                            if p.x > -4, p.y > -4, p.x < reach.x, p.y < reach.y {
                                disc(p, radius: group.radius, sides: group.radius > 1.4 ? 12 : 6)
                            }
                        }
                    }
                    if !r.isEmpty { shapes.stars.append((r, group)) }
                }
            }
        }
        if fill > 0.01 {
            shapes.land = range {
                for (i, ring) in g.land.enumerated() where i != g.homeLand { fillRing(ring) }
                // The land you stand on fills right up to the horizon: everything below the horizon,
                // minus the inside of its outline. Flipping the stencil twice does the subtraction.
                if let home = g.homeLand {
                    let below = Clip.polygon(cam.cornerRays(margin: 6), planes: [-cam.upInDevice])
                    if below.count >= 3 {
                        fan(below)
                        fillRing(g.land[home])
                    }
                }
                // Lakes flip back to water.
                for ring in g.lakes { fillRing(ring) }
            }
        }
        if lines > 0.01 {
            let width = 1.3 - 0.3 * fill
            shapes.coast = range { for ring in g.land { strokeRing(ring, width: width) } }
        }
        if fill > 0.01 {
            shapes.lakeShores = range { for ring in g.lakes { strokeRing(ring, width: 1) } }
            shapes.borders = range { for line in g.borders { if let first = line.first { stroke(line.dropFirst(), from: first, width: 0.8) } } }
            // A dashed polar axis through a marked core.
            shapes.axis = range {
                if let (a, b, _, _) = Clip.segment(m * g.northPole, m * g.southPole, planes: planes) {
                    let p = project(a), q = project(b)
                    let len = simd_length(q - p)
                    if len > 1 {
                        let dir = (q - p) / len
                        var t: Float = 0
                        while t < len {
                            quad(p + dir * t, p + dir * min(t + 6, len), width: 1.2)
                            t += 11
                        }
                    }
                }
            }
            shapes.poles = range {
                for pole in [g.northPole, g.southPole] {
                    if let p = onScreen(pole, margin: 10) { disc(p, radius: 3) }
                }
            }
            shapes.core = range {
                if let p = onScreen(g.core, margin: 20) {
                    disc(p, radius: 9.75, inner: 8.25)
                    disc(p, radius: 3.5)
                }
            }
        }
        return shapes
    }
}
