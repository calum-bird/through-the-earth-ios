// Renders assets/icon.svg to the 1024 px app icon (opaque, as the App Store requires).
// Usage: swift tools/make_icon.swift assets/icon.svg ThroughTheEarth/Assets.xcassets/AppIcon.appiconset/icon-1024.png
import AppKit
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count == 3, let svg = NSImage(contentsOfFile: args[1]) else {
    FileHandle.standardError.write(Data("usage: make_icon.swift <icon.svg> <out.png>\n".utf8))
    exit(1)
}
let side = 1024
let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
svg.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: args[2]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
CGImageDestinationFinalize(dest)
