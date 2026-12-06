import SwiftUI

/// Exactly five things on two rows: flag, name, show-only-this, close; then population and distance.
struct CityCard: View {
    @ObservedObject var model: AppModel
    var index: Int

    private var focused: Bool { model.focused == index }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                // The flag opens a small popover naming the country, so the row never reflows
                // and long city names keep their room.
                Button {
                    model.showCountry.toggle()
                } label: {
                    Text(flagEmoji(model.data.country[index]))
                        .font(.system(size: 21))
                        .frame(minWidth: 28, minHeight: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.regions.countryName(model.data.country[index]))
                .popover(isPresented: $model.showCountry, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
                    HStack(spacing: 8) {
                        Text(flagEmoji(model.data.country[index])).font(.system(size: 20))
                        Text(model.regions.countryName(model.data.country[index]))
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .fixedSize()
                    .presentationCompactAdaptation(.popover)
                    .preferredColorScheme(.dark)
                }

                Text(model.data.names[index])
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(1)

                Spacer(minLength: 4)

                RoundButton(systemName: "viewfinder", label: "Show only this city", size: 36, iconSize: 16,
                            tint: focused ? .focusCyan : .white, active: focused) {
                    withAnimation(.ui) { model.toggleFocusOnSelected() }
                }
                RoundButton(systemName: "xmark", label: "Close", size: 36, iconSize: 14) {
                    withAnimation(.ui) {
                        model.focused = nil
                        model.select(nil)
                    }
                }
            }

            HStack {
                (Text(model.populationText(index)).foregroundColor(.nearWhite)
                 + Text(" people").foregroundColor(.quietGrey))
                Spacer()
                if let d = model.distanceParts(index) {
                    (Text(d.number).foregroundColor(.nearWhite)
                     + Text(" \(d.unit)").foregroundColor(.quietGrey))
                }
            }
            .font(.system(size: 15))
            .monospacedDigit()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .cardSurface()
    }
}
