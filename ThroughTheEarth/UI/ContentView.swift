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
