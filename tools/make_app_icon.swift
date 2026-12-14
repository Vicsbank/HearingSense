// Draws the app icon (1024 px, sRGB, no alpha).
//
//   swift tools/make_app_icon.swift apps/ios/HearingSense/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png
//
// Six white bars of a sound's level on a gradient from mint to blue. The Dynamic Island's own
// glyph (`IslandBrandMark` in IslandViews) draws the same six bars; keep the heights in step.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: swift tools/make_app_icon.swift <output.png>\n".utf8))
    exit(2)
}
let side = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [CGFloat((hex >> 16) & 255) / 255, CGFloat((hex >> 8) & 255) / 255,
                                            CGFloat(hex & 255) / 255, alpha])!
}
func gradient(_ colors: [CGColor]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
}

// No alpha channel: the App Store rejects icons that have one.
let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!

// Background, top left to bottom right (Core Graphics has y upwards), and a soft light at the top left.
context.drawLinearGradient(gradient([rgb(0x22E6B8), rgb(0x2A62F5)]), start: CGPoint(x: 0, y: 1024), end: CGPoint(x: 1024, y: 0),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
let light = CGPoint(x: 260, y: 860)
context.drawRadialGradient(gradient([rgb(0xFFFFFF, 0.28), rgb(0xFFFFFF, 0)]), startCenter: light, startRadius: 0,
                           endCenter: light, endRadius: 700, options: [])

// The bars, centred, with a soft shadow below them.
let heights: [CGFloat] = [150, 330, 560, 250, 420, 190]
let width: CGFloat = 74, gap: CGFloat = 50
let total = CGFloat(heights.count) * width + CGFloat(heights.count - 1) * gap
context.setShadow(offset: CGSize(width: 0, height: -14), blur: 40, color: rgb(0x0A2A7A, 0.35))
context.setFillColor(rgb(0xFFFFFF))
for (index, height) in heights.enumerated() {
    let bar = CGRect(x: (1024 - total) / 2 + CGFloat(index) * (width + gap), y: 512 - height / 2, width: width, height: height)
    context.addPath(CGPath(roundedRect: bar, cornerWidth: width / 2, cornerHeight: width / 2, transform: nil))
    context.fillPath()
}

let url = URL(fileURLWithPath: CommandLine.arguments[1])
guard let image = context.makeImage(),
      let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
else { exit(1) }
CGImageDestinationAddImage(destination, image, nil)
exit(CGImageDestinationFinalize(destination) ? 0 : 1)
