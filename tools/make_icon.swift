// Draws the 1024 pt app icon: a horizon over the Earth seen from inside, with a city glowing through.
// Usage: swift tools/make_icon.swift <out.png>
import AppKit
import ImageIO
import UniformTypeIdentifiers
let size = 1024.0
let space = CGColorSpace(name: CGColorSpace.sRGB)!
// No alpha channel: App Store icons must be opaque.
let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
func c(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}
// Sky to ground.
let bg = CGGradient(colorsSpace: space, colors: [c(0x05070a), c(0x0d1117), c(0x1b2533)] as CFArray, locations: [0, 0.45, 1])!
ctx.drawLinearGradient(bg, start: .zero, end: CGPoint(x: 0, y: size), options: [])
// The globe below the horizon (y up in AppKit).
let horizonY = size * 0.62
let center = CGPoint(x: size / 2, y: horizonY - size * 0.62)
let r = size * 0.62
ctx.saveGState()
ctx.addRect(CGRect(x: 0, y: 0, width: size, height: horizonY))
ctx.clip()
ctx.setFillColor(c(0x174d84, 0.85))
ctx.fillEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
// Land masses.
ctx.setFillColor(c(0x74a865, 0.9))
let land = CGMutablePath()
land.move(to: CGPoint(x: 0, y: horizonY))
land.addCurve(to: CGPoint(x: size * 0.42, y: horizonY - 120), control1: CGPoint(x: 160, y: horizonY - 30), control2: CGPoint(x: 300, y: horizonY - 160))
land.addCurve(to: CGPoint(x: size * 0.30, y: horizonY - 330), control1: CGPoint(x: 520, y: horizonY - 90), control2: CGPoint(x: 420, y: horizonY - 300))
land.addCurve(to: CGPoint(x: 0, y: horizonY - 260), control1: CGPoint(x: 180, y: horizonY - 360), control2: CGPoint(x: 80, y: horizonY - 300))
land.closeSubpath()
land.move(to: CGPoint(x: size * 0.62, y: horizonY - 300))
land.addCurve(to: CGPoint(x: size * 0.86, y: horizonY - 420), control1: CGPoint(x: 720, y: horizonY - 250), control2: CGPoint(x: 860, y: horizonY - 330))
land.addCurve(to: CGPoint(x: size * 0.62, y: horizonY - 300), control1: CGPoint(x: 820, y: horizonY - 520), control2: CGPoint(x: 600, y: horizonY - 420))
ctx.addPath(land)
ctx.fillPath()
// Fade towards the antipode.
let fade = CGGradient(colorsSpace: space, colors: [c(0x0d1117, 0), c(0x0d1117, 0.55)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(fade, start: CGPoint(x: 0, y: horizonY), end: CGPoint(x: 0, y: 0), options: [])
ctx.restoreGState()
// Horizon.
ctx.setStrokeColor(c(0xffffff, 0.75))
ctx.setLineWidth(10)
ctx.move(to: CGPoint(x: 0, y: horizonY)); ctx.addLine(to: CGPoint(x: size, y: horizonY)); ctx.strokePath()
// N above the horizon.
let n = NSAttributedString(string: "N", attributes: [.font: NSFont.systemFont(ofSize: 120, weight: .heavy), .foregroundColor: NSColor(cgColor: c(0xff6b6b))!])
n.draw(at: NSPoint(x: size / 2 - n.size().width / 2, y: horizonY + 30))
// A city seen through the Earth.
let city = CGPoint(x: size * 0.56, y: size * 0.30)
let glow = CGGradient(colorsSpace: space, colors: [c(0x00e5ff, 0.7), c(0x00e5ff, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: city, startRadius: 0, endCenter: city, endRadius: 150, options: [])
ctx.setStrokeColor(c(0xffffff)); ctx.setLineWidth(16)
ctx.strokeEllipse(in: CGRect(x: city.x - 62, y: city.y - 62, width: 124, height: 124))
ctx.setFillColor(c(0xff5a5f))
ctx.fillEllipse(in: CGRect(x: city.x - 38, y: city.y - 38, width: 76, height: 76))
let url = URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL
let dest = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
CGImageDestinationFinalize(dest)
