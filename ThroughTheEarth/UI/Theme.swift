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

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                  blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
    }
}
