import SwiftUI

/// One full-screen view: camera feed, an overlay on top, and five small controls.
struct ContentView: View {
    @StateObject private var model = AppModel()

    var body: some View {
        ZStack {
            Viewport(model: model)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)
                bottom
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .onAppear { model.start() }
    }

    private var topBar: some View {
        ZStack(alignment: .top) {
            HStack(alignment: .top, spacing: 12) {
                SearchControl(model: model)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !model.searchOpen {
                    RoundButton(systemName: "gearshape.fill", active: model.settingsOpen) {
                        withAnimation(.ui) { model.settingsOpen.toggle() }
                    }
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
                }
            }
            if let f = model.focused, !model.searchOpen, !model.settingsOpen, f < model.data.count {
                FocusChip(name: model.data.names[f]) { withAnimation(.ui) { model.focused = nil } }
                    .padding(.top, 6)
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .overlay(alignment: .topTrailing) {
            if model.settingsOpen {
                SettingsPanel(model: model)
                    .padding(.top, 56)
                    .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .topTrailing)))
            }
        }
        .animation(.ui, value: model.searchOpen)
        .animation(.ui, value: model.settingsOpen)
        .animation(.ui, value: model.focused)
        .zIndex(1)
    }

    private var bottom: some View {
        VStack(alignment: .trailing, spacing: 12) {
            if let s = model.selected, s < model.data.count, !model.searchOpen {
                CityCard(model: model, index: s)
                    .transition(.offset(y: 24).combined(with: .opacity).combined(with: .scale(scale: 0.96, anchor: .bottom)))
            }
            MapToggle(mode: $model.mapMode)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .animation(.ui, value: model.selected)
    }
}

/// Shown only in focus mode: "Only Paris ✕". Tapping it returns to all cities.
struct FocusChip: View {
    var name: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text("Only \(name)").lineLimit(1)
                Text("✕").foregroundStyle(Color.quietGrey)
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Color.focusCyan)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .glass(Capsule())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 220)
    }
}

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
