import SwiftUI

/// A full-width tab bar along the bottom: no map, coastlines only, full map.
/// Tap a tab, or swipe along the bar and the highlight follows your finger.
struct MapToggle: View {
    @Binding var mode: MapMode
    /// Left edge of the highlight while a finger is down, in points.
    @State private var dragX: CGFloat?
    @State private var haptic = UISelectionFeedbackGenerator()

    private let height: CGFloat = 52
    private let pad: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            let modes = MapMode.allCases
            let segment = (geo.size.width - 2 * pad) / CGFloat(modes.count)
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
                        if dragX == nil { haptic.prepare() }
                        let fingerX = g.location.x - pad
                        let moved = abs(g.translation.width) > 6
                        // A tap jumps; a swipe carries the highlight with the finger.
                        withAnimation(moved ? .interactiveSpring(response: 0.18, dampingFraction: 0.9) : .ui) {
                            dragX = min(max(fingerX - segment / 2, 0), segment * CGFloat(modes.count - 1))
                        }
                        let index = min(max(Int(fingerX / segment), 0), modes.count - 1)
                        if modes[index] != mode {
                            haptic.selectionChanged()
                            withAnimation(.ui) { mode = modes[index] }
                        }
                    }
                    .onEnded { _ in
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.78)) { dragX = nil }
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
        }
    }
}

/// A globe for each map mode: struck through (no map), outlined (coastlines only), solid (full map).
/// The active one is white; the others are a quiet blue-grey.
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
            }
        }
        .frame(width: 21, height: 21)
    }
}
