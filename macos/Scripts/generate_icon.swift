#!/usr/bin/env swift
import Foundation
import AppKit

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output-iconset-dir>\n", stderr)
    exit(1)
}

let iconsetURL = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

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

for (name, px) in specs {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let rect = NSRect(x: 0, y: 0, width: s, height: s)
    let path = NSBezierPath(roundedRect: rect.insetBy(dx: s * 0.06, dy: s * 0.06), xRadius: s * 0.22, yRadius: s * 0.22)

    let bg = NSGradient(colors: [
        NSColor(calibratedRed: 0.09, green: 0.10, blue: 0.15, alpha: 1.0),
        NSColor(calibratedRed: 0.18, green: 0.12, blue: 0.22, alpha: 1.0)
    ])!
    bg.draw(in: path, angle: -45)

    // Warm Vesper amber sound-wave bars
    let barColor = NSColor(calibratedRed: 0.94, green: 0.62, blue: 0.28, alpha: 1.0)
    barColor.setFill()
    let heights: [CGFloat] = [0.24, 0.44, 0.60, 0.40, 0.28]
    let barW = s * 0.075
    let gap = s * 0.055
    let totalW = CGFloat(heights.count) * barW + CGFloat(heights.count - 1) * gap
    let startX = (s - totalW) / 2.0
    for (i, hFrac) in heights.enumerated() {
        let h = s * hFrac
        let x = startX + CGFloat(i) * (barW + gap)
        let y = (s - h) / 2.0
        let bar = NSBezierPath(roundedRect: NSRect(x: x, y: y, width: barW, height: h), xRadius: barW / 2, yRadius: barW / 2)
        bar.fill()
    }

    NSColor.white.withAlphaComponent(0.18).setStroke()
    path.lineWidth = max(1, s * 0.014)
    path.stroke()

    NSGraphicsContext.restoreGraphicsState()
    let png = rep.representation(using: .png, properties: [:])!
    try png.write(to: iconsetURL.appendingPathComponent(name))
}
