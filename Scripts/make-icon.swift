#!/usr/bin/env swift
// Renders the app icon into NtfyClient/Assets.xcassets/AppIcon.appiconset.
//   swift Scripts/make-icon.swift
import AppKit

let canvas: CGFloat = 1024
let outDir = URL(fileURLWithPath: "NtfyClient/Assets.xcassets/AppIcon.appiconset", isDirectory: true)

func render(size: Int) -> Data {
    let scale = CGFloat(size) / canvas
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let cg = NSGraphicsContext.current!.cgContext
    cg.scaleBy(x: scale, y: scale)

    // macOS icon grid: 824pt body centered on a 1024 canvas.
    let body = NSRect(x: 100, y: 100, width: 824, height: 824)
    let shape = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
    shadow.shadowBlurRadius = 28
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.set()
    NSColor.black.setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    NSGradient(colors: [
        NSColor(srgbRed: 0.27, green: 0.78, blue: 0.67, alpha: 1),
        NSColor(srgbRed: 0.10, green: 0.45, blue: 0.40, alpha: 1),
    ])!.draw(in: body, angle: -90)
    // Soft highlight across the top.
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.18), NSColor.white.withAlphaComponent(0)])!
        .draw(in: NSRect(x: body.minX, y: body.midY, width: body.width, height: body.height / 2), angle: -90)
    NSGraphicsContext.restoreGraphicsState()

    // White bell.
    let config = NSImage.SymbolConfiguration(pointSize: 440, weight: .semibold)
    let bell = NSImage(systemSymbolName: "bell.fill", accessibilityDescription: nil)!.withSymbolConfiguration(config)!
    let tinted = NSImage(size: bell.size, flipped: false) { rect in
        bell.draw(in: rect)
        NSColor.white.set()
        rect.fill(using: .sourceAtop)
        return true
    }
    let bellRect = NSRect(
        x: body.midX - bell.size.width / 2, y: body.midY - bell.size.height / 2 - 10,
        width: bell.size.width, height: bell.size.height
    )
    NSGraphicsContext.saveGraphicsState()
    let bellShadow = NSShadow()
    bellShadow.shadowColor = NSColor.black.withAlphaComponent(0.22)
    bellShadow.shadowBlurRadius = 18
    bellShadow.shadowOffset = NSSize(width: 0, height: -8)
    bellShadow.set()
    tinted.draw(in: bellRect)
    NSGraphicsContext.restoreGraphicsState()

    // Notification dot, ringed in the background color.
    let dot = NSRect(x: bellRect.maxX - 150, y: bellRect.maxY - 150, width: 150, height: 150)
    NSColor(srgbRed: 0.33, green: 0.77, blue: 0.67, alpha: 1).setFill()
    NSBezierPath(ovalIn: dot.insetBy(dx: -18, dy: -18)).fill()
    NSColor(srgbRed: 1.0, green: 0.30, blue: 0.27, alpha: 1).setFill()
    NSBezierPath(ovalIn: dot).fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let sizes: [(points: Int, scale: Int)] = [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)]
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
var images: [[String: String]] = []
for (points, scale) in sizes {
    let pixels = points * scale
    let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    try render(size: pixels).write(to: outDir.appendingPathComponent(name))
    images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    .write(to: outDir.appendingPathComponent("Contents.json"))
try #"{"info":{"author":"xcode","version":1}}"#.write(
    to: outDir.deletingLastPathComponent().appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
print("Wrote \(sizes.count) icons to \(outDir.path)")
