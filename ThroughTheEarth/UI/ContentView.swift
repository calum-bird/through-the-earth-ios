import SwiftUI

/// One full-screen view: camera feed, an overlay on top, and a handful of small controls.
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
            if let target = model.guessTarget, target < model.data.count {
                // A round replaces the usual controls with the city to find and a way out.
                HStack(alignment: .top, spacing: 12) {
                    GuessPrompt(model: model, index: target)
                    Spacer(minLength: 0)
                    RoundButton(systemName: "xmark", label: "End game") { withAnimation(.ui) { model.endGuessing() } }
                }
                .transition(.opacity.combined(with: .offset(y: -12)))
            } else if model.guess == .finished {
                HStack {
                    Spacer(minLength: 0)
                    RoundButton(systemName: "xmark", label: "End game") { withAnimation(.ui) { model.endGuessing() } }
                }
                .transition(.opacity)
            } else {
                HStack(alignment: .top, spacing: 12) {
                    SearchControl(model: model)
                        .frame(maxWidth: model.searchOpen ? .infinity : nil, alignment: .leading)
                    if !model.searchOpen {
                        RoundButton(systemName: "play.fill", label: "Play", active: model.guess == .choosing) {
                            withAnimation(.ui) { model.toggleGuessMenu() }
                        }
                        .opacity(model.canPlay ? 1 : 0.4)
                        .disabled(!model.canPlay)
                        .transition(.scale(scale: 0.5).combined(with: .opacity))

                        // The focus chip sits in the room between the buttons.
                        ZStack {
                            if let f = model.focused, !model.settingsOpen, model.guess == nil, f < model.data.count {
                                FocusChip(name: model.data.names[f]) { withAnimation(.ui) { model.focused = nil } }
                                    .padding(.top, 4)
                                    .transition(.scale(scale: 0.85).combined(with: .opacity))
                            }
                        }
                        .frame(maxWidth: .infinity)

                        RoundButton(systemName: "gearshape.fill", label: "Settings", active: model.settingsOpen) {
                            withAnimation(.ui) {
                                if model.guess == .choosing { model.toggleGuessMenu() }
                                model.settingsOpen.toggle()
                            }
                        }
                        .transition(.scale(scale: 0.5).combined(with: .opacity))
                    }
                }
                .transition(.opacity)
            }
        }
        .overlay(alignment: .topLeading) {
            if model.guess == .choosing {
                DifficultyMenu(model: model)
                    .padding(.top, 56)
                    .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: UnitPoint(x: 0.3, y: 0))))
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
        .animation(.ui, value: model.guess)
        .zIndex(1)
    }

    private var bottom: some View {
        VStack(alignment: .trailing, spacing: 12) {
            switch model.guess {
            case .aiming:
                if model.difficulty.guided {
                    GuessHint(text: "Follow the arrow until the city is under the crosshair")
                        .transition(.opacity)
                }
                LockInButton(belowHorizon: model.aimBelowHorizon) { withAnimation(.ui) { model.lockIn() } }
                    .transition(.offset(y: 24).combined(with: .opacity))
            case .revealed(let result):
                GuessResultCard(model: model, result: result)
                    .transition(.offset(y: 24).combined(with: .opacity).combined(with: .scale(scale: 0.96, anchor: .bottom)))
                GuessButton(title: model.guessIsLastRound ? "See score" : "Next city", systemName: "arrow.right") {
                    withAnimation(.ui) { model.advanceGuessing() }
                }
                .transition(.offset(y: 24).combined(with: .opacity))
            case .finished:
                GuessSummaryCard(model: model)
                    .transition(.offset(y: 24).combined(with: .opacity).combined(with: .scale(scale: 0.96, anchor: .bottom)))
                if model.difficulty.guided {
                    // A guided score is not one to share; the tutorial leads on to picking a real game.
                    GuessButton(title: "Play a game", systemName: "arrow.right") {
                        withAnimation(.ui) { model.chooseGuessDifficulty() }
                    }
                    .transition(.offset(y: 24).combined(with: .opacity))
                } else {
                    HStack(spacing: 12) {
                        GuessButton(title: "Play again", systemName: "arrow.counterclockwise") {
                            withAnimation(.ui) { model.startGuessing(model.difficulty) }
                        }
                        GuessShareButton(text: model.guessShareText)
                    }
                    .transition(.offset(y: 24).combined(with: .opacity))
                }
            default:
                if let s = model.selected, s < model.data.count, !model.searchOpen {
                    CityCard(model: model, index: s)
                        .transition(.offset(y: 24).combined(with: .opacity).combined(with: .scale(scale: 0.96, anchor: .bottom)))
                }
                MapToggle(mode: $model.mapMode)
                    .transition(.offset(y: 24).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .animation(.ui, value: model.selected)
        .animation(.ui, value: model.guess)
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
        .accessibilityLabel("Showing only \(name)")
        .accessibilityHint("Shows all cities again")
        .frame(maxWidth: 220)
    }
}
