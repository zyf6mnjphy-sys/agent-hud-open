import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Render each macOS icon size directly. The needle points through the gap
// in the dial so the silhouette still reads in ToolHub's small login list.
func drawIcon(pixels: Int) -> CGImage {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                            bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(pixels) / 1024
    let small = pixels <= 32
    context.scaleBy(x: scale, y: scale)
    let tile = CGPath(roundedRect: CGRect(x: 88, y: 88, width: 848, height: 848),
                      cornerWidth: 194, cornerHeight: 194, transform: nil)
    let white = CGColor(gray: 1, alpha: 1)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10), blur: 22,
                      color: CGColor(red: 0, green: 0.15, blue: 0.42, alpha: 0.25))
    context.addPath(tile)
    context.setFillColor(white)
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(tile)
    context.clip()
    let colors = [
        CGColor(red: 0.08, green: 0.86, blue: 0.76, alpha: 1),
        CGColor(red: 0.00, green: 0.62, blue: 0.86, alpha: 1),
        CGColor(red: 0.12, green: 0.32, blue: 0.87, alpha: 1)
    ]
    let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
    context.drawLinearGradient(gradient, start: CGPoint(x: 275, y: 960), end: CGPoint(x: 730, y: 70),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    context.addPath(tile)
    context.setLineWidth(12)
    context.setStrokeColor(white.copy(alpha: 0.20)!)
    context.strokePath()
    context.restoreGState()

    let pivot = CGPoint(x: 512, y: 444)
    context.setFillColor(white)
    context.setStrokeColor(white)
    context.setLineCap(.round)
    context.setLineWidth(small ? 86 : 76)
    let needleGap: CGFloat = small ? 20 : 16
    let tickGap: CGFloat = small ? 17 : 13
    if !small {
        context.setShadow(offset: CGSize(width: 0, height: -8), blur: 12,
                          color: CGColor(red: 0, green: 0.22, blue: 0.48, alpha: 0.18))
    }
    for (start, end) in [(-34, 45 - needleGap), (45 + needleGap, 135 - tickGap), (135 + tickGap, 214)] {
        context.addArc(center: pivot, radius: 265, startAngle: start * .pi / 180,
                       endAngle: end * .pi / 180, clockwise: false)
        context.strokePath()
    }

    context.translateBy(x: pivot.x, y: pivot.y)
    context.rotate(by: .pi / 4)
    let needle = CGMutablePath()
    let radius: CGFloat = small ? 86 : 78
    let tip: CGFloat = small ? 24 : 19
    needle.addArc(center: .zero, radius: radius, startAngle: .pi / 2, endAngle: .pi * 1.5, clockwise: false)
    needle.addLine(to: CGPoint(x: 224, y: -tip))
    needle.addArc(center: CGPoint(x: 224, y: 0), radius: tip, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: false)
    needle.closeSubpath()
    context.addPath(needle)
    if pixels > 16 { context.addEllipse(in: CGRect(x: -30, y: -30, width: 60, height: 60)) }
    context.fillPath(using: .evenOdd)
    return context.makeImage()!
}

guard CommandLine.arguments.count == 2 else {
    fatalError("Usage: swift generate_icon.swift <output.iconset>")
}
let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let filename = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        let file = directory.appendingPathComponent(filename)
        let dest = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, drawIcon(pixels: size * scale), nil)
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
    }
}
