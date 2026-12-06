import SwiftUI
import UIKit

/// The menu under the play button: the tutorial, or how obscure the cities are. Picking one starts the first round.
struct DifficultyMenu: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Difficulty.allCases) { level in
                if level != Difficulty.allCases.first { Divider().overlay(Color.white.opacity(0.08)) }
                Button {
                    withAnimation(.ui) { model.startGuessing(level) }
                } label: {
                    HStack {
                        Text(level.title)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.white)
                        Spacer(minLength: 16)
                        Text(level.caption)
                            .font(.system(size: 13))
                            .foregroundStyle(Color.quietGrey)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(width: 270)
        .glass(RoundedRectangle(cornerRadius: 18, style: .continuous))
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

/// How far off the guess was, and what it was actually pointing at.
struct GuessResultCard: View {
    @ObservedObject var model: AppModel
    var result: GuessResult

    var body: some View {
        let miss = model.distanceParts(km: result.missKm)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(miss.number)
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(.white)
                    .monospacedDigit()
                Text("\(miss.unit) off")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Color.quietGrey)
                Spacer(minLength: 8)
                Text("+\(result.points)")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(Color.focusCyan)
                    .monospacedDigit()
            }
            if let pointedAt {
                Text(pointedAt)
                    .font(.system(size: 15))
                    .foregroundStyle(Color.nearWhite)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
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

/// The end of a game: the total, and each city with how far off the guess was and what it scored.
struct GuessSummaryCard: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(model.guessTotal)")
                    .font(.system(size: 44, weight: .bold))
                    .foregroundStyle(.white)
                Text("/ \(GuessGame.rounds * GuessGame.maxPoints)")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Color.quietGrey)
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
            Text("\(round.points)")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.focusCyan)
                .frame(minWidth: 30, alignment: .trailing)
        }
        .monospacedDigit()
        .frame(height: 38)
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
