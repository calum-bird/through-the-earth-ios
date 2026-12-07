import SwiftUI
import UIKit

/// The settings: a 16-bar histogram of city sizes with one slider, and switches for what shows in the sky.
struct SettingsPanel: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: "person.2.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.quietGrey)
                    .accessibilityHidden(true)
                Text("\(SettingsPanel.readout(model.cutoff))+")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Spacer()
                Text("\(model.cutoffCount.formatted()) places")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.quietGrey)
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            .animation(.snappy(duration: 0.18), value: model.cutoff)

            CutoffSlider(model: model)

            VStack(spacing: 0) {
                ForEach(SkyLayer.allCases, id: \.self) { layer in
                    Divider().overlay(Color.white.opacity(0.08))
                    // Until it is touched, a switch shows its default, which for all but the Sun follows
                    // night and day. Touching it saves the choice.
                    SkySwitch(title: layer.title, systemName: SettingsPanel.symbol(layer),
                              isOn: Binding(get: { model.shows(layer) }, set: { model.setShows(layer, $0) }))
                        // Night mode shows the whole night sky, so those switches are held on.
                        .disabled(model.forcesOn(layer))
                        .opacity(model.forcesOn(layer) ? 0.5 : 1)
                }
                Divider().overlay(Color.white.opacity(0.08))
            }

            Credits()
        }
        .padding(16)
        .frame(maxWidth: 360)
        .glass(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private static func symbol(_ layer: SkyLayer) -> String {
        switch layer {
        case .sun: return "sun.max.fill"
        case .moon: return "moon.fill"
        case .planets: return "circle.circle.fill"
        case .stars: return "sparkles"
        }
    }

    /// Two significant figures: 1.0M, 250k, 2.5k.
    static func readout(_ p: Int) -> String {
        let x = Double(p)
        func two(_ v: Double, _ suffix: String) -> String {
            v >= 10 ? String(format: "%.0f%@", v, suffix) : String(format: "%.1f%@", v, suffix)
        }
        if x >= 1_000_000 { return two(x / 1_000_000, "M") }
        if x >= 1_000 { return two(x / 1_000, "k") }
        return "\(p)"
    }
}

/// One switch for a group of things drawn in the sky.
private struct SkySwitch: View {
    var title: String
    var systemName: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 10) {
                Image(systemName: systemName)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.quietGrey)
                    .frame(width: 20)
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white)
            }
        }
        .tint(Color.sliderBlue)
        .frame(height: 40)
    }
}

/// Data credits, folded away until asked for.
private struct Credits: View {
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.ui) { open.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Text("Credits")
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                    Spacer()
                }
                .font(.system(size: 12))
                .foregroundStyle(Color.white.opacity(0.45))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if open {
                Text("Places from [GeoNames](https://www.geonames.org/), CC BY 4.0.\nMap from [Natural Earth](https://www.naturalearthdata.com/), public domain.\nStars and constellations from [d3-celestial](https://github.com/ofrohn/d3-celestial), © 2015 Olaf Frohn, BSD 3-Clause.")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.quietGrey)
                    .tint(Color.sliderBlue)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
        .padding(.top, 2)
    }
}

/// Log scale from 10M on the left to 1k on the right, so sliding right adds smaller places.
/// Bars left of the thumb are blue; bar height is the count raised to the power 0.4.
private struct CutoffSlider: View {
    @ObservedObject var model: AppModel
    @State private var dragT: Double?
    @State private var notch: Int?
    @State private var haptic = UIImpactFeedbackGenerator(style: .light)

    private let thumb: CGFloat = 24
    private let histogramHeight: CGFloat = 54

    var body: some View {
        let t = dragT ?? AppModel.slider(forPopulation: model.cutoff)
        GeometryReader { geo in
            let inset = thumb / 2
            let width = geo.size.width - 2 * inset
            let heights = model.histogram.map { pow(Double($0), 0.4) }
            let maxH = max(heights.max() ?? 1, 1)
            VStack(spacing: 6) {
                HStack(alignment: .bottom, spacing: 2) {
                    ForEach(0..<heights.count, id: \.self) { i in
                        let lit = Double(i) / Double(heights.count) < t - 1e-9
                        RoundedRectangle(cornerRadius: 2)
                            .fill(lit ? Color.sliderBlue : Color.white.opacity(0.18))
                            .frame(height: max(2, histogramHeight * heights[i] / maxH))
                            .animation(.easeOut(duration: 0.2), value: lit)
                    }
                }
                .frame(height: histogramHeight, alignment: .bottom)
                .padding(.horizontal, inset)
                .animation(.ui, value: model.histogram)

                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.18)).frame(height: 4)
                        .padding(.horizontal, inset)
                    Capsule().fill(Color.sliderBlue).frame(width: max(0, width * t), height: 4)
                        .padding(.leading, inset)
                    Circle()
                        .fill(.white)
                        .frame(width: thumb, height: thumb)
                        .shadow(color: .black.opacity(0.4), radius: 3)
                        .scaleEffect(dragT == nil ? 1 : 1.15)
                        .animation(.ui, value: dragT == nil)
                        .offset(x: width * t)
                }
                .frame(height: thumb)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { g in
                            if dragT == nil { haptic.prepare() }
                            let nt = min(max((g.location.x - inset) / width, 0), 1)
                            dragT = nt
                            let p = AppModel.population(atSlider: nt)
                            if p != model.cutoff { model.cutoff = p }
                            // One light bump each time the thumb crosses into another histogram bar.
                            let n = min(Int(nt * Double(heights.count)), heights.count - 1)
                            if let last = notch, last != n { haptic.impactOccurred(intensity: 0.7) }
                            notch = n
                        }
                        .onEnded { _ in dragT = nil; notch = nil }
                )

                HStack {
                    Text("10M").frame(maxWidth: .infinity, alignment: .leading)
                    Text("100k").frame(maxWidth: .infinity, alignment: .center)
                    Text("1k").frame(maxWidth: .infinity, alignment: .trailing)
                }
                .font(.system(size: 11))
                .foregroundStyle(Color.white.opacity(0.45))
            }
        }
        .frame(height: histogramHeight + thumb + 30)
        // A hand-built slider: VoiceOver gets one adjustable control that moves a histogram bar at a time.
        .accessibilityElement()
        .accessibilityLabel("Smallest city shown")
        .accessibilityValue("\(SettingsPanel.readout(model.cutoff)) people or more, \(model.cutoffCount.formatted()) places")
        .accessibilityAdjustableAction { direction in
            let bars = Double(max(model.histogram.count, 1))
            let t = AppModel.slider(forPopulation: model.cutoff) + (direction == .increment ? 1 : -1) / bars
            model.cutoff = AppModel.population(atSlider: min(max(t, 0), 1))
        }
    }
}
