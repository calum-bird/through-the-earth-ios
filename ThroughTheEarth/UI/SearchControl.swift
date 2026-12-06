import SwiftUI

/// A 44 pt magnifier that grows into a text field with a results list. Picking a result enters focus
/// mode on that place. Search finds a place to look at; it never moves you.
///
/// The button and the field are one piece of glass that changes width, so opening and closing
/// is a single motion instead of a swap.
struct SearchControl: View {
    @ObservedObject var model: AppModel
    @FocusState private var fieldFocused: Bool

    private var open: Bool { model.searchOpen }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: open ? 16 : 18, weight: .semibold))
                    .foregroundStyle(open ? Color.quietGrey : .white)
                    .frame(width: 20)

                if open {
                    TextField("", text: $model.query, prompt: Text("Paris, Springfield, IL…").foregroundColor(Color.quietGrey))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .focused($fieldFocused)
                        .onSubmit { if let first = model.results.first { withAnimation(.ui) { model.pickResult(first) } } }
                        .foregroundStyle(.white)
                        .onAppear { fieldFocused = true }
                        .transition(.opacity)

                    Button(action: close) {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close search")
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
                }
            }
            .padding(.leading, open ? 14 : 0)
            .padding(.trailing, open ? 6 : 0)
            .frame(maxWidth: open ? .infinity : 44, minHeight: 44, maxHeight: 44)
            .glass(Capsule())
            .contentShape(Capsule())
            .onTapGesture { openSearch() }
            // Closed, the whole capsule is one button; open, its field and close button speak for themselves.
            .accessibilityElement(children: open ? .contain : .ignore)
            .accessibilityLabel("Search")
            .accessibilityAddTraits(open ? [] : .isButton)
            .accessibilityAction { openSearch() }

            if open && !model.results.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(model.results, id: \.self) { i in
                            ResultRow(model: model, index: i)
                                .onTapGesture { withAnimation(.ui) { model.pickResult(i) } }
                                .accessibilityElement(children: .combine)
                                .accessibilityAddTraits(.isButton)
                                .accessibilityAction { withAnimation(.ui) { model.pickResult(i) } }
                            if i != model.results.last { Divider().overlay(Color.white.opacity(0.08)) }
                        }
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .frame(maxHeight: 360)
                .fixedSize(horizontal: false, vertical: true)
                .glass(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .transition(.opacity.combined(with: .offset(y: -10)).combined(with: .scale(scale: 0.97, anchor: .top)))
            }
        }
        .animation(.ui, value: model.results.isEmpty)
        .onChange(of: model.searchOpen) { _, isOpen in
            if !isOpen { fieldFocused = false }
        }
    }

    private func openSearch() {
        guard !open else { return }
        withAnimation(.ui) {
            model.settingsOpen = false
            model.searchOpen = true
        }
    }

    private func close() {
        fieldFocused = false
        withAnimation(.ui) {
            model.query = ""
            model.searchOpen = false
        }
    }
}

private struct ResultRow: View {
    @ObservedObject var model: AppModel
    var index: Int

    var body: some View {
        HStack(spacing: 10) {
            Text(flagEmoji(model.data.country[index])).font(.system(size: 22))
            VStack(alignment: .leading, spacing: 1) {
                Text(model.data.names[index])
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                Text(model.subtitle(index))
                    .font(.system(size: 13))
                    .foregroundStyle(Color.quietGrey)
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 1) {
                Text(model.distanceText(index))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.nearWhite)
                Text(AppModel.compactPopulation(Int(model.data.population[index])))
                    .font(.system(size: 12))
                    .foregroundStyle(Color.quietGrey)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }
}
