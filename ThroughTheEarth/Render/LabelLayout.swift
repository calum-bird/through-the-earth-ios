import CoreGraphics
import simd

/// One city that won a place on screen this frame.
struct PlacedLabel {
    var index: Int
    var point: CGPoint
    var box: CGRect
    /// 0 at the horizon (beside you), 1 at the antipode.
    var far: Float
}

/// Style that varies with distance: names shrink from 16 pt to 12 pt and fade from 100% to 70%.
enum LabelStyle {
    static let maxNameSize: CGFloat = 16
    static let minNameSize: CGFloat = 12
    static let distanceSize: CGFloat = 11

    static func nameSize(far: Float) -> CGFloat { maxNameSize - (maxNameSize - minNameSize) * CGFloat(far) }
    static func opacity(far: Float) -> CGFloat { 1 - 0.3 * CGFloat(far) }

    /// Label box: from 6 pt right of the dot, 11 pt above to 19 pt below, as wide as the name plus 40 pt.
    static func box(at p: CGPoint, nameWidth: CGFloat) -> CGRect {
        CGRect(x: p.x + 6, y: p.y - 11, width: nameWidth + 40, height: 30)
    }

    /// Dot radius grows with population from 4 pt to 8 pt, scaled by 0.8 to 1.2 for nearness.
    static func dotRadius(population: Int32, far: Float) -> CGFloat {
        let l = log10(Double(max(population, 1)))
        let t = min(max((l - 3) / (7.3 - 3), 0), 1)
        return CGFloat(4 + 4 * t) * CGFloat(1.2 - 0.4 * far)
    }
}

/// Picks which city labels are drawn, every frame, over cities at or above the cutoff, largest first.
///
/// 1. Skip cities behind the camera or off screen (beyond the margins below).
/// 2. Stop after 1,500 on-screen cities.
/// 3. A city within about 26 pt (across and down) of an accepted label's dot is absorbed by it.
/// 4. Otherwise measure its label box.
/// 5. If the box overlaps an accepted box, drop the city; if not, accept it.
///
/// Only labelled cities are drawn: there are no anonymous dots, and absorbed neighbours leave no mark.
///
/// Steps 3 and 5 have hysteresis so labels do not blink as the view moves: a city drawn last frame
/// keeps its place until it clearly collides, and a city not drawn needs clear room before it appears.
struct LabelLayout {
    /// Labels extend to the right of their dot, so a city to the left of the screen is decided
    /// well before its dot arrives; the knock-on changes then happen at the edge, not mid-screen.
    static let leftMargin: CGFloat = 240
    static let offscreenMargin: CGFloat = 40
    static let maxOnScreen = 1500
    static let mergeDistance: CGFloat = 26
    /// Hysteresis: merge distance and box padding for cities that were / were not drawn last frame.
    static let mergeSlack: CGFloat = 6
    static let stickyInset = CGSize(width: 5, height: 4)
    static let newcomerPad = CGSize(width: 8, height: 5)

    private let cell: CGFloat = 64
    private var cols = 0, rows = 0
    private var origin = CGPoint.zero
    private var dotCells: [[Int32]] = []
    private var boxCells: [[Int32]] = []
    private(set) var placed: [PlacedLabel] = []
    private var previous = Set<Int>()

    /// - Parameters:
    ///   - directions: east/north/up chord vectors from the viewer to each city.
    ///   - far: central angle / π for each city.
    ///   - count: how many rows (largest first) pass the population cutoff.
    ///   - pinned: a city to place first whenever it is on screen (the selected one).
    ///   - nameWidth: width of a city's name at the size it will be drawn.
    mutating func run(camera: ViewCamera,
                      directions: UnsafeBufferPointer<SIMD3<Float>>,
                      far: UnsafeBufferPointer<Float>,
                      count: Int,
                      pinned: Int? = nil,
                      nameWidth: (Int, Float) -> CGFloat) {
        let w = camera.size.width, h = camera.size.height
        let m = LabelLayout.offscreenMargin, lm = LabelLayout.leftMargin
        origin = CGPoint(x: -lm - 80, y: -m - 60)
        cols = Int(((w + lm + m + 460) / cell).rounded(.up)) + 1
        rows = Int(((h + 2 * m + 120) / cell).rounded(.up)) + 1
        if dotCells.count != cols * rows {
            dotCells = Array(repeating: [], count: cols * rows)
            boxCells = Array(repeating: [], count: cols * rows)
        } else {
            for i in 0..<dotCells.count { dotCells[i].removeAll(keepingCapacity: true); boxCells[i].removeAll(keepingCapacity: true) }
        }
        previous.removeAll(keepingCapacity: true)
        for l in placed { previous.insert(l.index) }
        placed.removeAll(keepingCapacity: true)

        let bounds = CGRect(x: -lm, y: -m, width: w + lm + m, height: h + 2 * m)
        let n = min(count, directions.count)

        if let pinned, pinned < directions.count, let p = camera.project(enu: directions[pinned]), bounds.contains(p) {
            accept(index: pinned, point: p, far: far[pinned], box: LabelStyle.box(at: p, nameWidth: nameWidth(pinned, far[pinned])))
        }

        var onScreen = 0
        for i in 0..<n where i != pinned {
            let d = camera.toDevice(directions[i])
            guard d.z < -1e-6 else { continue }
            let s = camera.focal / -d.z
            let p = CGPoint(x: CGFloat(camera.cx + d.x * s), y: CGFloat(camera.cy - d.y * s))
            guard bounds.contains(p) else { continue }
            onScreen += 1
            if onScreen > LabelLayout.maxOnScreen { break }
            let sticky = previous.contains(i)
            let merge = LabelLayout.mergeDistance + (sticky ? -LabelLayout.mergeSlack : LabelLayout.mergeSlack / 1.5)
            if nearAcceptedDot(p, within: merge) { continue }
            let box = LabelStyle.box(at: p, nameWidth: nameWidth(i, far[i]))
            let test = sticky
                ? box.insetBy(dx: LabelLayout.stickyInset.width, dy: LabelLayout.stickyInset.height)
                : box.insetBy(dx: -LabelLayout.newcomerPad.width, dy: -LabelLayout.newcomerPad.height)
            if overlapsAcceptedBox(test) { continue }
            accept(index: i, point: p, far: far[i], box: box)
        }
    }

    mutating func clear() {
        placed.removeAll(keepingCapacity: true)
        previous.removeAll(keepingCapacity: true)
    }

    /// The accepted label under a tap: a box that contains it, else the nearest dot within 44 pt.
    func hit(_ point: CGPoint) -> Int? {
        if let l = placed.first(where: { $0.box.insetBy(dx: 0, dy: -4).contains(point) }) { return l.index }
        var best: (Int, CGFloat)?
        for l in placed {
            let d = hypot(l.point.x - point.x, l.point.y - point.y)
            if d < 44 && d < (best?.1 ?? .infinity) { best = (l.index, d) }
        }
        return best?.0
    }

    // MARK: Grid

    private func cellIndex(_ p: CGPoint) -> (Int, Int) {
        (min(max(Int((p.x - origin.x) / cell), 0), cols - 1), min(max(Int((p.y - origin.y) / cell), 0), rows - 1))
    }

    private mutating func accept(index: Int, point: CGPoint, far: Float, box: CGRect) {
        let id = Int32(placed.count)
        placed.append(PlacedLabel(index: index, point: point, box: box, far: far))
        let (cx, cy) = cellIndex(point)
        dotCells[cy * cols + cx].append(id)
        let (x0, y0) = cellIndex(box.origin)
        let (x1, y1) = cellIndex(CGPoint(x: box.maxX, y: box.maxY))
        for y in y0...y1 { for x in x0...x1 { boxCells[y * cols + x].append(id) } }
    }

    private func nearAcceptedDot(_ p: CGPoint, within distance: CGFloat) -> Bool {
        let (cx, cy) = cellIndex(p)
        for y in max(cy - 1, 0)...min(cy + 1, rows - 1) {
            for x in max(cx - 1, 0)...min(cx + 1, cols - 1) {
                for id in dotCells[y * cols + x] {
                    let q = placed[Int(id)].point
                    if abs(q.x - p.x) <= distance && abs(q.y - p.y) <= distance { return true }
                }
            }
        }
        return false
    }

    private func overlapsAcceptedBox(_ box: CGRect) -> Bool {
        let (x0, y0) = cellIndex(box.origin)
        let (x1, y1) = cellIndex(CGPoint(x: box.maxX, y: box.maxY))
        for y in y0...y1 {
            for x in x0...x1 {
                for id in boxCells[y * cols + x] where placed[Int(id)].box.intersects(box) { return true }
            }
        }
        return false
    }
}
