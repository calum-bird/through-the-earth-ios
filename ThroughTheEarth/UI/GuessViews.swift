import SwiftUI
import UIKit

/// The menu under the play button: the tutorial, then three levels. Tapping a level starts the first
/// round; its info dot opens a popover saying how big its cities are and how much the prompt gives away.
struct DifficultyMenu: View {
    @ObservedObject var model: AppModel
    @State private var explaining: Difficulty?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Difficulty.allCases) { level in
                if level != Difficulty.allCases.first { Divider().overlay(Color.white.opacity(0.08)) }
                HStack(spacing: 0) {
                    Button {
                        withAnimation(.ui) { model.startGuessing(level) }
                    } label: {
                        Text(level.title)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.leading, 16)
                            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if let info = level.info {
                        Button {
                            explaining = explaining == level ? nil : level
                        } label: {
                            Image(systemName: "info.circle")
                                .font(.system(size: 17))
                                .foregroundStyle(Color.quietGrey)
                                .frame(width: 48, height: 48)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("About \(level.title)")
                        .popover(isPresented: Binding(get: { explaining == level },
                                                      set: { if !$0, explaining == level { explaining = nil } }),
                                 attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
                            VStack(alignment: .leading, spacing: 10) {
                                infoLine("person.2.fill", info.size)
                                infoLine("text.bubble.fill", info.hint)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .fixedSize()
                            .presentationCompactAdaptation(.popover)
                            .preferredColorScheme(.dark)
                        }
                    }
                }
            }
        }
        .frame(width: 200)
        .glass(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func infoLine(_ systemName: String, _ text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: systemName)
                .font(.system(size: 13))
                .foregroundStyle(Color.quietGrey)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white)
        }
    }
}

/// Top left during a round: the city to find and, depending on the level, its region and country.
struct GuessPrompt: View {
    @ObservedObject var model: AppModel
    var index: Int

    /// "🇯🇵 Kanagawa, Japan", or as much of it as the level gives away. Once the guess is locked in
    /// there is nothing left to hide.
    private var place: String? {
        var level = (region: true, country: true)
        if case .aiming = model.guess { level = (model.difficulty.namesRegion, model.difficulty.namesCountry) }
        if level.country { return "\(flagEmoji(model.data.country[index])) \(model.subtitle(index))" }
        return level.region ? model.regionName(index) : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(model.difficulty.guided ? "TUTORIAL" : "FIND") · \(model.guessRoundNumber) OF \(GuessGame.rounds)")
                .font(.system(size: 11, weight: .semibold))
                .kerning(1.2)
                .foregroundStyle(Color.quietGrey)
            Text(model.data.names[index])
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(.white)
            if let place {
                Text(place)
                    .font(.system(size: 14))
                    .foregroundStyle(Color.quietGrey)
                    .transition(.opacity)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .cardSurface()
    }
}

/// The one bright control on screen: lock in a guess, or move on to the next city.
struct GuessButton: View {
    var title: String
    var systemName: String
    var enabled = true
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemName).font(.system(size: 16, weight: .semibold))
                Text(title).font(.system(size: 17, weight: .semibold))
            }
            .foregroundStyle(enabled ? Color.black : Color.quietGrey)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(enabled ? Color.white : .clear, in: Capsule())
            .glass(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .animation(.ui, value: enabled)
    }
}

/// Bottom of the screen while aiming.
///
/// Whether the aim is below the horizon is handed in by the parent rather than observed here: a button
/// that is still sliding in can miss the first update, and then shows the hint until the aim crosses again.
struct LockInButton: View {
    var belowHorizon: Bool
    var action: () -> Void
    @State private var haptic = UINotificationFeedbackGenerator()

    var body: some View {
        GuessButton(title: belowHorizon ? "Lock in" : "Aim below the horizon",
                    systemName: belowHorizon ? "scope" : "arrow.down",
                    enabled: belowHorizon) {
            haptic.notificationOccurred(.success)
            action()
        }
        .onAppear { haptic.prepare() }
    }
}

/// How far off the guess was, what it was actually pointing at, and the points as a ring that fills.
struct GuessResultCard: View {
    @ObservedObject var model: AppModel
    var result: GuessResult

    var body: some View {
        let miss = model.distanceParts(km: result.missKm)
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(GuessVerdict.text(points: result.points))
                    .font(.system(size: 11, weight: .semibold))
                    .kerning(1.2)
                    .foregroundStyle(Color.focusCyan)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(miss.number)
                        .font(.system(size: 34, weight: .bold))
                        .foregroundStyle(.white)
                        .monospacedDigit()
                    Text("\(miss.unit) off")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(Color.quietGrey)
                }
                if let pointedAt {
                    Text(pointedAt)
                        .font(.system(size: 15))
                        .foregroundStyle(Color.nearWhite)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            ScoreRing(points: result.points)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .cardSurface()
    }

    /// "You pointed at Osaka, Japan" when the aim landed on or beside a city; otherwise how far from the nearest.
    private var pointedAt: String? {
        guard let i = result.nearest, i < model.data.count else { return nil }
        let place = "\(model.data.names[i]), \(model.regions.countryName(model.data.country[i]))"
        if i == result.target, result.nearestKm < 100 { return "Right on \(model.data.names[i])." }
        if result.nearestKm < 100 { return "You pointed at \(place)." }
        let d = model.distanceParts(km: result.nearestKm)
        return "You pointed \(d.number) \(d.unit) from \(place)."
    }
}

/// A word for the score, so the number has a meaning before anyone learns the scale.
enum GuessVerdict {
    static func text(points: Int) -> String {
        switch points {
        case GuessGame.maxPoints...: return "BULLSEYE"
        case 75...: return "SO CLOSE"
        case 50...: return "RIGHT NEIGHBOURHOOD"
        case 25...: return "RIGHT PART OF THE WORLD"
        case 1...: return "A LONG WAY OFF"
        default: return "NOT EVEN CLOSE"
        }
    }
}

/// The points for one guess: a ring that fills as the number counts up from zero.
struct ScoreRing: View {
    var points: Int
    @State private var shown = 0.0

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.12), lineWidth: 5)
            Circle()
                .trim(from: 0, to: shown / Double(GuessGame.maxPoints))
                .stroke(Color.focusCyan, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: -2) {
                RollingNumber(value: shown)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(.white)
                    .monospacedDigit()
                Text("pts")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.quietGrey)
            }
        }
        .frame(width: 72, height: 72)
        .onAppear {
            // Start once the card has slid in, so the count is seen from zero.
            withAnimation(.easeOut(duration: 0.9).delay(0.3)) { shown = Double(points) }
        }
        .accessibilityElement()
        .accessibilityLabel("\(points) points")
    }
}

/// A whole number that counts through the values in between when it is animated.
private struct RollingNumber: View, Animatable {
    var value: Double
    var animatableData: Double {
        get { value }
        set { value = newValue }
    }
    var body: some View { Text("\(Int(value.rounded()))") }
}

/// The end of a game: the total, a bar for each round, and each city with how far off the guess was.
struct GuessSummaryCard: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(model.guessTotal)")
                    .font(.system(size: 44, weight: .bold))
                    .foregroundStyle(.white)
                Text("/ \(GuessGame.rounds * GuessGame.maxPoints) pts")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Color.quietGrey)
                Spacer(minLength: 8)
                RoundBars(points: model.guessRounds.map(\.points))
            }
            .monospacedDigit()

            VStack(spacing: 0) {
                ForEach(Array(model.guessRounds.enumerated()), id: \.offset) { _, round in
                    Divider().overlay(Color.white.opacity(0.08))
                    row(round)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .cardSurface()
    }

    private func row(_ round: GuessResult) -> some View {
        let miss = model.distanceParts(km: round.missKm)
        return HStack(spacing: 8) {
            Text(flagEmoji(model.data.country[round.target])).font(.system(size: 17))
            Text(model.data.names[round.target])
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text("\(miss.number) \(miss.unit)")
                .font(.system(size: 14))
                .foregroundStyle(Color.quietGrey)
            (Text("\(round.points)").font(.system(size: 15, weight: .semibold)).foregroundColor(.focusCyan)
             + Text(" pts").font(.system(size: 12, weight: .medium)).foregroundColor(.quietGrey))
                .frame(minWidth: 54, alignment: .trailing)
        }
        .monospacedDigit()
        .frame(height: 38)
    }
}

/// The game at a glance: one bar per round, as tall as its points.
private struct RoundBars: View {
    var points: [Int]
    @State private var grown = false
    private let height: CGFloat = 30

    var body: some View {
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(Array(points.enumerated()), id: \.offset) { i, p in
                ZStack(alignment: .bottom) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule().fill(Color.focusCyan)
                        .frame(height: grown ? max(6, height * CGFloat(p) / CGFloat(GuessGame.maxPoints)) : 6)
                        .opacity(p > 0 ? 1 : 0)
                        .animation(.spring(response: 0.5, dampingFraction: 0.7).delay(0.3 + 0.08 * Double(i)), value: grown)
                }
                .frame(width: 6, height: height)
            }
        }
        .onAppear { grown = true }
        .accessibilityHidden(true)
    }
}

/// The system share sheet with the final score and a link to the app, as a round button beside "Play again".
struct GuessShareButton: View {
    var text: String

    var body: some View {
        ShareLink(item: text) {
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .offset(y: -1)
                .frame(width: 52, height: 52)
                .glass(Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

/// One line of help above the button during the tutorial.
struct GuessHint: View {
    var text: String

    var body: some View {
        Text(text)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(Color.nearWhite)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .glass(Capsule())
            .frame(maxWidth: .infinity)
    }
}
