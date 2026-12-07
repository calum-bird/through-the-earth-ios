import SwiftUI

/// A full-width tab bar along the bottom: no map, coastlines only, full map, night sky.
/// Tap a tab, or take hold of the highlight and slide it along.
struct MapToggle: View {
    @Binding var mode: MapMode
    /// Left edge of the highlight while a finger is down, in points.
    @State private var dragX: CGFloat?
    /// Where the highlight sat when the finger came down; it moves from there by as far as the finger does.
    @State private var anchor: CGFloat = 0
    @State private var haptic = UISelectionFeedbackGenerator()

    private let height: CGFloat = 52
    private let pad: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            let modes = MapMode.allCases
            let segment = (geo.size.width - 2 * pad) / CGFloat(modes.count)
            let last = segment * CGFloat(modes.count - 1)
            let x = dragX ?? CGFloat(mode.rawValue) * segment
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(dragX == nil ? 0.18 : 0.26))
                    .frame(width: segment, height: height - 2 * pad)
                    .offset(x: x)
                HStack(spacing: 0) {
                    ForEach(modes, id: \.self) { m in
                        MapModeIcon(mode: m, active: mode == m)
                            .frame(width: segment, height: height - 2 * pad)
                    }
                }
            }
            .padding(pad)
            .contentShape(Capsule())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        func pick(_ index: Int) {
                            guard modes[index] != mode else { return }
                            haptic.selectionChanged()
                            withAnimation(.ui) { mode = modes[index] }
                        }
                        guard dragX != nil else {
                            // Finger down: the highlight goes to the tab under it, and rests exactly where
                            // it will stay, so a tap is one movement with nothing to settle afterwards.
                            haptic.prepare()
                            let index = min(max(Int((g.startLocation.x - pad) / segment), 0), modes.count - 1)
                            anchor = CGFloat(index) * segment
                            withAnimation(.ui) { dragX = anchor }
                            pick(index)
                            return
                        }
                        // A slide: the highlight keeps its place under the finger, and the mode is
                        // whichever tab most of it covers.
                        let next = min(max(anchor + g.translation.width, 0), last)
                        guard next != dragX else { return }
                        withAnimation(.interactiveSpring(response: 0.12, dampingFraction: 0.92)) { dragX = next }
                        pick(Int((next / segment).rounded()))
                    }
                    .onEnded { g in
                        // A flick carries on to the tab it was heading for.
                        if abs(g.translation.width) > 10 {
                            let landing = min(max(anchor + g.predictedEndTranslation.width, 0), last)
                            let index = Int((landing / segment).rounded())
                            if modes[index] != mode { haptic.selectionChanged() }
                            withAnimation(.ui) { mode = modes[index]; dragX = nil }
                        } else {
                            withAnimation(.ui) { dragX = nil }
                        }
                    }
            )
        }
        .frame(height: height)
        .glass(Capsule())
        // The bar is drawn and dragged by hand, so VoiceOver gets it as one adjustable control.
        .accessibilityElement()
        .accessibilityLabel("Map")
        .accessibilityValue(mode.spokenName)
        .accessibilityAdjustableAction { direction in
            let next = mode.rawValue + (direction == .increment ? 1 : -1)
            if let m = MapMode(rawValue: next) { mode = m }
        }
    }
}

private extension MapMode {
    var spokenName: String {
        switch self {
        case .none: return "No map"
        case .coastlines: return "Coastlines only"
        case .full: return "Full map"
        case .night: return "Night sky"
        }
    }
}

/// A globe for each map mode: struck through (no map), outlined (coastlines only), solid (full map);
/// and a crescent moon with a star for the night sky. The active one is white; the others are a quiet blue-grey.
struct MapModeIcon: View {
    var mode: MapMode
    var active: Bool

    static let quiet = Color(hex: 0x9aa5b4)

    var body: some View {
        Canvas { ctx, size in
            let tint = active ? Color.white : MapModeIcon.quiet
            let line: CGFloat = 2
            let r = min(size.width, size.height) / 2 - line / 2
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let disc = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            // Meridians as a pointed lens from pole to pole, and the equator.
            var grid = Path()
            grid.move(to: CGPoint(x: c.x, y: c.y - r))
            grid.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: CGPoint(x: c.x - r * 1.05, y: c.y))
            grid.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: CGPoint(x: c.x + r * 1.05, y: c.y))
            grid.move(to: CGPoint(x: c.x - r, y: c.y))
            grid.addLine(to: CGPoint(x: c.x + r, y: c.y))
            let stroke = StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round)

            switch mode {
            case .none:
                ctx.drawLayer { g in
                    g.opacity = active ? 0.55 : 0.4
                    g.stroke(disc, with: .color(tint), style: stroke)
                    g.stroke(grid, with: .color(tint), style: stroke)
                }
                var slash = Path()
                slash.move(to: CGPoint(x: c.x - r * 0.82, y: c.y - r * 0.82))
                slash.addLine(to: CGPoint(x: c.x + r * 0.82, y: c.y + r * 0.82))
                ctx.stroke(slash, with: .color(tint), style: StrokeStyle(lineWidth: line + 0.6, lineCap: .round))
            case .coastlines:
                ctx.stroke(disc, with: .color(tint), style: stroke)
                ctx.stroke(grid, with: .color(tint), style: stroke)
            case .full:
                // A solid globe with the grid cut out of it.
                ctx.drawLayer { g in
                    let full = Path(ellipseIn: CGRect(x: c.x - r - line / 2, y: c.y - r - line / 2,
                                                      width: 2 * r + line, height: 2 * r + line))
                    g.fill(full, with: .color(tint))
                    g.blendMode = .destinationOut
                    g.stroke(grid, with: .color(.black), style: StrokeStyle(lineWidth: line * 0.85, lineCap: .round, lineJoin: .round))
                }
            case .night:
                // A crescent: a disc with a bite taken out of its upper right.
                ctx.drawLayer { g in
                    let m = r * 0.92
                    let moon = CGPoint(x: c.x - r * 0.12, y: c.y + r * 0.12)
                    g.fill(Path(ellipseIn: CGRect(x: moon.x - m, y: moon.y - m, width: 2 * m, height: 2 * m)), with: .color(tint))
                    g.blendMode = .destinationOut
                    let bite = CGPoint(x: moon.x + m * 0.48, y: moon.y - m * 0.48)
                    g.fill(Path(ellipseIn: CGRect(x: bite.x - m * 0.84, y: bite.y - m * 0.84, width: 1.68 * m, height: 1.68 * m)),
                           with: .color(.black))
                }
                // A four-pointed star in the bite.
                let star = CGPoint(x: c.x + r * 0.5, y: c.y - r * 0.5), long = r * 0.46, short = r * 0.13
                var sparkle = Path()
                for i in 0..<8 {
                    let angle = CGFloat(i) * .pi / 4, reach = i % 2 == 0 ? long : short
                    let p = CGPoint(x: star.x + reach * sin(angle), y: star.y - reach * cos(angle))
                    if i == 0 { sparkle.move(to: p) } else { sparkle.addLine(to: p) }
                }
                sparkle.closeSubpath()
                ctx.fill(sparkle, with: .color(tint))
            }
        }
        .frame(width: 21, height: 21)
    }
}
