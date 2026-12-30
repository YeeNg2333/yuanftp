import AppKit
import CoreGraphics
import Foundation

let outputDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "build/YuanFTP.iconset"
let fm = FileManager.default
try? fm.removeItem(atPath: outputDir)
try fm.createDirectory(atPath: outputDir, withIntermediateDirectories: true)

func renderIcon(size: Int) -> Data {
    let s = CGFloat(size)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!

    // Rounded macOS squircle background
    let pad = s * 0.08
    let rect = CGRect(x: pad, y: pad, width: s - pad * 2, height: s - pad * 2)
    let radius = s * 0.22
    let bgPath = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.addPath(bgPath)
    ctx.clip()

    // Gradient: deep ocean blue -> electric cyan-teal
    let colors = [
        CGColor(red: 0.05, green: 0.28, blue: 0.68, alpha: 1.0),
        CGColor(red: 0.08, green: 0.66, blue: 0.78, alpha: 1.0)
    ] as CFArray
    let grad = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: s, y: s), options: [])

    // Subtle soft glow highlight
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.14))
    ctx.fillEllipse(in: CGRect(x: s * 0.12, y: s * 0.56, width: s * 0.76, height: s * 0.45))

    // Draw stylized bi-directional transfer arrows inside a rounded folder silhouette
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.96))
    ctx.setLineWidth(s * 0.068)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    // Up arrow (upload)
    let upX = s * 0.36
    ctx.move(to: CGPoint(x: upX, y: s * 0.28))
    ctx.addLine(to: CGPoint(x: upX, y: s * 0.70))
    ctx.move(to: CGPoint(x: upX - s * 0.11, y: s * 0.58))
    ctx.addLine(to: CGPoint(x: upX, y: s * 0.71))
    ctx.addLine(to: CGPoint(x: upX + s * 0.11, y: s * 0.58))
    ctx.strokePath()

    // Down arrow (download)
    let dnX = s * 0.64
    ctx.move(to: CGPoint(x: dnX, y: s * 0.72))
    ctx.addLine(to: CGPoint(x: dnX, y: s * 0.30))
    ctx.move(to: CGPoint(x: dnX - s * 0.11, y: s * 0.42))
    ctx.addLine(to: CGPoint(x: dnX, y: s * 0.29))
    ctx.addLine(to: CGPoint(x: dnX + s * 0.11, y: s * 0.42))
    ctx.strokePath()

    // Bottom thin dock bar symbolizing local Mac <-> server bridge
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.85))
    let barRect = CGRect(x: s * 0.24, y: s * 0.18, width: s * 0.52, height: s * 0.045)
    let barPath = CGPath(roundedRect: barRect, cornerWidth: s * 0.022, cornerHeight: s * 0.022, transform: nil)
    ctx.addPath(barPath)
    ctx.fillPath()

    let cgImage = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: cgImage)
    return rep.representation(using: .png, properties: [:])!
}

let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in sizes {
    let data = renderIcon(size: px)
    let url = URL(fileURLWithPath: outputDir).appendingPathComponent(filename)
    try data.write(to: url)
}
print("Generated iconset at \(outputDir)")
