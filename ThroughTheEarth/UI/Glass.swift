import SwiftUI
import UIKit

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255,
                  blue: Double(hex & 0xff) / 255, opacity: opacity)
    }
    static let focusCyan = Color(hex: 0x00e5ff)
    static let sliderBlue = Color(hex: 0x4c8dff)
    static let nearWhite = Color(white: 0.94)
    static let quietGrey = Color(white: 0.62)
}

extension Animation {
    /// The one spring every control uses, so the chrome moves as a piece.
    static let ui = Animation.spring(response: 0.36, dampingFraction: 0.84)
}

struct BlurView: UIViewRepresentable {
    var style: UIBlurEffect.Style = .systemUltraThinMaterialDark
    func makeUIView(context: Context) -> UIVisualEffectView { UIVisualEffectView(effect: UIBlurEffect(style: style)) }
    func updateUIView(_ v: UIVisualEffectView, context: Context) {}
}

/// Dark translucent glass (#000000a0, blurred, 1 pt #ffffff30 border) so chrome reads on any camera image.
struct Glass<S: InsettableShape>: ViewModifier {
    var shape: S
    var tint: Color = Color.black.opacity(Double(0xa0) / 255)
    var border: Color = Color.white.opacity(Double(0x30) / 255)

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    BlurView()
                    tint
                }
                .clipShape(shape)
            }
            .overlay(shape.strokeBorder(border, lineWidth: 1))
    }
}

extension View {
    func glass<S: InsettableShape>(_ shape: S) -> some View { modifier(Glass(shape: shape)) }

    /// The city card's surface: #0b0e12 at 90%, 18 pt radius, blurred, 1 pt #ffffff1f border.
    func cardSurface() -> some View {
        modifier(Glass(shape: RoundedRectangle(cornerRadius: 18, style: .continuous),
                       tint: Color(hex: 0x0b0e12, opacity: 0.9),
                       border: Color.white.opacity(Double(0x1f) / 255)))
    }
}

/// A round glass icon button.
struct RoundButton: View {
    var systemName: String
    var size: CGFloat = 44
    var iconSize: CGFloat = 18
    var tint: Color = .white
    var active = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(active ? Color.white.opacity(0.16) : .clear, in: Circle())
                .glass(Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}
