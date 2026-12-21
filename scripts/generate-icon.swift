import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate-icon.swift <output-iconset-dir>\n", stderr)
    exit(1)
}

let outputDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

let specs: [(String, Int)] = [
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

func drawIcon(size: Int) -> Data {
    let s = CGFloat(size)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: size * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        fatalError("Could not create CGContext")
    }

    ctx.interpolationQuality = .high
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // macOS standard squircle canvas padding (~9.7%)
    let pad = s * 0.098
    let bodyRect = CGRect(x: pad, y: pad, width: s - pad * 2, height: s - pad * 2)
    let cornerRadius = bodyRect.width * 0.225
    let squirclePath = CGPath(roundedRect: bodyRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Subtle drop shadow
    if size >= 64 {
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -s * 0.02),
            blur: s * 0.045,
            color: NSColor(calibratedWhite: 0, alpha: 0.35).cgColor
        )
        ctx.setFillColor(NSColor(calibratedRed: 0.08, green: 0.09, blue: 0.13, alpha: 1.0).cgColor)
        ctx.addPath(squirclePath)
        ctx.fillPath()
        ctx.restoreGState()
    }

    // Clip to squircle for gradient fills
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.clip()

    // Base dark slate gradient
    let bgColors = [
        NSColor(calibratedRed: 0.13, green: 0.14, blue: 0.20, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.06, green: 0.07, blue: 0.10, alpha: 1.0).cgColor
    ] as CFArray
    if let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: bodyRect.midX, y: bodyRect.maxY),
            end: CGPoint(x: bodyRect.midX, y: bodyRect.minY),
            options: []
        )
    }

    // Warm crimson-coral ambient glow near top center
    let glowColors = [
        NSColor(calibratedRed: 1.0, green: 0.28, blue: 0.32, alpha: 0.36).cgColor,
        NSColor(calibratedRed: 0.90, green: 0.18, blue: 0.28, alpha: 0.08).cgColor,
        NSColor(calibratedRed: 0.90, green: 0.18, blue: 0.28, alpha: 0.0).cgColor
    ] as CFArray
    if let glow = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 0.45, 1.0]) {
        ctx.drawRadialGradient(
            glow,
            startCenter: CGPoint(x: bodyRect.midX, y: bodyRect.minY + bodyRect.height * 0.62),
            startRadius: 0,
            endCenter: CGPoint(x: bodyRect.midX, y: bodyRect.minY + bodyRect.height * 0.62),
            endRadius: bodyRect.width * 0.68,
            options: []
        )
    }

    // Crisp rim highlight
    ctx.setStrokeColor(NSColor(calibratedWhite: 1.0, alpha: 0.14).cgColor)
    ctx.setLineWidth(max(1.0, s * 0.012))
    ctx.addPath(squirclePath)
    ctx.strokePath()
    ctx.restoreGState()

    // Draw minimalist purge/trash emblem
    let cx = bodyRect.midX
    let cy = bodyRect.midY - bodyRect.height * 0.02
    let u = bodyRect.width / 100.0
    let strokeW = max(1.1, 4.8 * u)

    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    // Stylized floating lid slightly tilted for kinetic "purging" feel
    ctx.saveGState()
    ctx.translateBy(x: cx, y: cy + 20 * u)
    ctx.rotate(by: 0.11)
    let lidPath = CGMutablePath()
    lidPath.move(to: CGPoint(x: -24 * u, y: 0))
    lidPath.addLine(to: CGPoint(x: 24 * u, y: 0))
    ctx.setStrokeColor(NSColor(calibratedRed: 1.0, green: 0.40, blue: 0.36, alpha: 1.0).cgColor)
    ctx.setLineWidth(strokeW)
    ctx.addPath(lidPath)
    ctx.strokePath()

    // Handle on lid
    let handleRect = CGRect(x: -8 * u, y: 2 * u, width: 16 * u, height: 7 * u)
    let handlePath = CGPath(roundedRect: handleRect, cornerWidth: 3.5 * u, cornerHeight: 3.5 * u, transform: nil)
    ctx.addPath(handlePath)
    ctx.strokePath()
    ctx.restoreGState()

    // Bin body (trapezoid with rounded bottom corners)
    let bodyPath = CGMutablePath()
    bodyPath.move(to: CGPoint(x: cx - 19 * u, y: cy + 12 * u))
    bodyPath.addLine(to: CGPoint(x: cx - 15.5 * u, y: cy - 21 * u))
    bodyPath.addQuadCurve(to: CGPoint(x: cx - 8.5 * u, y: cy - 27 * u), control: CGPoint(x: cx - 15 * u, y: cy - 27 * u))
    bodyPath.addLine(to: CGPoint(x: cx + 8.5 * u, y: cy - 27 * u))
    bodyPath.addQuadCurve(to: CGPoint(x: cx + 15.5 * u, y: cy - 21 * u), control: CGPoint(x: cx + 15 * u, y: cy - 27 * u))
    bodyPath.addLine(to: CGPoint(x: cx + 19 * u, y: cy + 12 * u))

    // Translucent interior fill
    let binFill = CGMutablePath()
    binFill.addPath(bodyPath)
    binFill.closeSubpath()
    ctx.setFillColor(NSColor(calibratedWhite: 1.0, alpha: 0.08).cgColor)
    ctx.addPath(binFill)
    ctx.fillPath()

    ctx.setStrokeColor(NSColor(calibratedWhite: 0.98, alpha: 0.96).cgColor)
    ctx.setLineWidth(strokeW)
    ctx.addPath(bodyPath)
    ctx.strokePath()

    // Inner vertical ribs
    ctx.setStrokeColor(NSColor(calibratedWhite: 0.98, alpha: 0.85).cgColor)
    ctx.setLineWidth(max(0.9, 3.6 * u))
    for offset in [-6.5, 6.5] as [CGFloat] {
        ctx.move(to: CGPoint(x: cx + offset * u, y: cy + 3 * u))
        ctx.addLine(to: CGPoint(x: cx + offset * 0.8 * u, y: cy - 17 * u))
        ctx.strokePath()
    }

    // Dissolution spark dots rising from lid (visible at >= 32px)
    if size >= 32 {
        let sparks: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (-11, 31, 2.8, 0.95),
            (4, 34, 3.3, 1.0),
            (17, 29, 2.2, 0.80),
            (-2, 26, 2.0, 0.70)
        ]
        for (dx, dy, r, a) in sparks {
            ctx.setFillColor(NSColor(calibratedRed: 1.0, green: 0.56, blue: 0.45, alpha: a).cgColor)
            let rect = CGRect(x: cx + (dx - r) * u, y: cy + (dy - r) * u, width: r * 2 * u, height: r * 2 * u)
            ctx.fillEllipse(in: rect)
        }
    }

    guard let image = ctx.makeImage() else {
        fatalError("Could not render CGImage")
    }
    let rep = NSBitmapImageRep(cgImage: image)
    guard let png = rep.representation(using: .png, properties: [:]) else {
        fatalError("Could not encode PNG")
    }
    return png
}

for (filename, size) in specs {
    let data = drawIcon(size: size)
    try data.write(to: outputDir.appendingPathComponent(filename))
}

print("Generated iconset at \(outputDir.path)")
