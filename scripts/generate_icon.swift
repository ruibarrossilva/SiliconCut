#!/usr/bin/env swift
import Foundation
import AppKit
import CoreGraphics

// Generates a crisp native macOS broadcast switcher icon (.iconset) for SiliconCut Studio.
guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output_iconset_dir>\n", stderr)
    exit(1)
}

let outputDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

func renderIcon(pixelSize: Int) -> Data? {
    let s = CGFloat(pixelSize)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    guard let ctx = NSGraphicsContext.current?.cgContext else {
        NSGraphicsContext.restoreGraphicsState()
        return nil
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // macOS Big Sur / Sequoia / Tahoe squircle padding
    let pad = s * 0.08
    let rect = CGRect(x: pad, y: pad, width: s - pad * 2, height: s - pad * 2)
    let corner = rect.width * 0.225
    let bgPath = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)

    // Deep obsidian studio metallic gradient
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    let cs = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        CGColor(red: 0.08, green: 0.11, blue: 0.18, alpha: 1.0),
        CGColor(red: 0.03, green: 0.04, blue: 0.08, alpha: 1.0)
    ] as CFArray
    if let grad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: s), end: CGPoint(x: 0, y: 0), options: [])
    }

    // Subtle top specular highlight
    let glossRect = CGRect(x: pad, y: s * 0.56, width: rect.width, height: rect.height * 0.44)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.05))
    ctx.fill(glossRect)

    // Dual Broadcast Tally Monitor frames (Green PVW left, Red PGM right)
    let monW = rect.width * 0.34
    let monH = rect.height * 0.25
    let monY = rect.minY + rect.height * 0.56
    let pvwRect = CGRect(x: rect.minX + rect.width * 0.11, y: monY, width: monW, height: monH)
    let pgmRect = CGRect(x: rect.maxX - rect.width * 0.11 - monW, y: monY, width: monW, height: monH)

    // PVW Screen (Green Tally)
    let pvwPath = CGPath(roundedRect: pvwRect, cornerWidth: s * 0.025, cornerHeight: s * 0.025, transform: nil)
    ctx.setFillColor(CGColor(red: 0.06, green: 0.24, blue: 0.14, alpha: 1.0))
    ctx.addPath(pvwPath); ctx.fillPath()
    ctx.setStrokeColor(CGColor(red: 0.15, green: 0.85, blue: 0.42, alpha: 1.0))
    ctx.setLineWidth(max(1.5, s * 0.022))
    ctx.addPath(pvwPath); ctx.strokePath()

    // PGM Screen (Red Tally)
    let pgmPath = CGPath(roundedRect: pgmRect, cornerWidth: s * 0.025, cornerHeight: s * 0.025, transform: nil)
    ctx.setFillColor(CGColor(red: 0.30, green: 0.07, blue: 0.09, alpha: 1.0))
    ctx.addPath(pgmPath); ctx.fillPath()
    ctx.setStrokeColor(CGColor(red: 0.96, green: 0.25, blue: 0.25, alpha: 1.0))
    ctx.setLineWidth(max(1.5, s * 0.022))
    ctx.addPath(pgmPath); ctx.strokePath()

    // Broadcast T-Bar & Switcher Cut Bar in bottom half
    let barY = rect.minY + rect.height * 0.22
    let barW = rect.width * 0.78
    let barH = rect.height * 0.22
    let barRect = CGRect(x: rect.midX - barW / 2, y: barY, width: barW, height: barH)
    let barPath = CGPath(roundedRect: barRect, cornerWidth: s * 0.035, cornerHeight: s * 0.035, transform: nil)
    ctx.setFillColor(CGColor(red: 0.12, green: 0.16, blue: 0.24, alpha: 0.95))
    ctx.addPath(barPath); ctx.fillPath()

    // 4 Illuminated Switcher Bus Keys inside bottom deck
    let keyColors: [CGColor] = [
        CGColor(red: 0.15, green: 0.82, blue: 0.40, alpha: 1.0),
        CGColor(red: 0.22, green: 0.56, blue: 0.98, alpha: 1.0),
        CGColor(red: 0.96, green: 0.62, blue: 0.10, alpha: 1.0),
        CGColor(red: 0.94, green: 0.24, blue: 0.24, alpha: 1.0)
    ]
    let gap = barW * 0.045
    let keyW = (barW - gap * 5) / 4
    let keyH = barH * 0.56
    let keyY = barRect.midY - keyH / 2
    for (idx, col) in keyColors.enumerated() {
        let kx = barRect.minX + gap + CGFloat(idx) * (keyW + gap)
        let kRect = CGRect(x: kx, y: keyY, width: keyW, height: keyH)
        let kPath = CGPath(roundedRect: kRect, cornerWidth: s * 0.018, cornerHeight: s * 0.018, transform: nil)
        ctx.setFillColor(col)
        ctx.addPath(kPath); ctx.fillPath()
    }

    // Center "CUT" diamond / play mark between monitors
    let cx = rect.midX
    let cy = monY + monH / 2
    let r = s * 0.048
    ctx.setFillColor(CGColor(red: 0.95, green: 0.97, blue: 1.0, alpha: 0.95))
    ctx.beginPath()
    ctx.move(to: CGPoint(x: cx - r * 0.7, y: cy - r))
    ctx.addLine(to: CGPoint(x: cx + r, y: cy))
    ctx.addLine(to: CGPoint(x: cx - r * 0.7, y: cy + r))
    ctx.closePath()
    ctx.fillPath()

    ctx.restoreGState()

    // Outer subtle metallic rim
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
    ctx.setLineWidth(max(1.0, s * 0.012))
    ctx.addPath(bgPath)
    ctx.strokePath()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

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

for (filename, px) in specs {
    if let png = renderIcon(pixelSize: px) {
        try png.write(to: outputDir.appendingPathComponent(filename))
    }
}
print("Generated AppIcon.iconset successfully at \(outputDir.path)")
