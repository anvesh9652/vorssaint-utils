// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Anvesh

import AppKit

/// Renders Relay Utilities' original icon and Text Actions' monochrome mark.
/// Usage: swift Tools/RelayMark.swift <app-icon.png> <template-glyph.png>
private func canvas(width: Int, height: Int, draw: () -> Void) -> Data? {
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: width,
        pixelsHigh: height,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }

    bitmap.size = NSSize(width: width, height: height)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    draw()
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])
}

private func capsule(center: NSPoint, width: CGFloat, height: CGFloat, degrees: CGFloat) -> NSBezierPath {
    let path = NSBezierPath(roundedRect: NSRect(x: -width / 2, y: -height / 2,
                                                width: width, height: height),
                            xRadius: height / 2, yRadius: height / 2)
    let transform = NSAffineTransform()
    transform.translateX(by: center.x, yBy: center.y)
    transform.rotate(byDegrees: degrees)
    path.transform(using: transform as AffineTransform)
    return path
}

private func save(_ data: Data?, to path: String) throws {
    guard let data else { throw NSError(domain: "RelayMark", code: 1) }
    try data.write(to: URL(fileURLWithPath: path), options: .atomic)
}

guard CommandLine.arguments.count == 3 else {
    fputs("Usage: RelayMark.swift <app-icon.png> <template-glyph.png>\n", stderr)
    exit(2)
}

let icon = canvas(width: 1024, height: 1024) {
    NSBezierPath(roundedRect: NSRect(x: 92, y: 92, width: 840, height: 840),
                 xRadius: 190, yRadius: 190).addClip()
    let bounds = NSRect(x: 0, y: 0, width: 1024, height: 1024)
    NSGradient(colors: [
        NSColor(calibratedRed: 0.10, green: 0.18, blue: 0.32, alpha: 1),
        NSColor(calibratedRed: 0.035, green: 0.075, blue: 0.15, alpha: 1)
    ])!.draw(in: bounds, angle: -35)

    let glow = NSBezierPath(ovalIn: NSRect(x: 180, y: 430, width: 700, height: 480))
    NSGradient(colors: [NSColor(calibratedRed: 0.24, green: 0.54, blue: 0.72, alpha: 0.25),
                        NSColor(calibratedRed: 0.24, green: 0.54, blue: 0.72, alpha: 0)])!
        .draw(in: glow, relativeCenterPosition: NSPoint(x: -0.2, y: 0.6))

    NSGraphicsContext.saveGraphicsState()
    capsule(center: NSPoint(x: 410, y: 600), width: 530, height: 192, degrees: 38).addClip()
    NSGradient(colors: [NSColor(calibratedRed: 0.35, green: 0.88, blue: 0.89, alpha: 1),
                        NSColor(calibratedRed: 0.15, green: 0.64, blue: 0.72, alpha: 1)])!
        .draw(in: bounds, angle: 45)
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    capsule(center: NSPoint(x: 614, y: 424), width: 530, height: 192, degrees: 38).addClip()
    NSGradient(colors: [NSColor(calibratedRed: 1.0, green: 0.83, blue: 0.56, alpha: 1),
                        NSColor(calibratedRed: 0.97, green: 0.52, blue: 0.36, alpha: 1)])!
        .draw(in: bounds, angle: 45)
    NSGraphicsContext.restoreGraphicsState()
}

let glyph = canvas(width: 128, height: 72) {
    NSColor.black.setStroke()
    for path in [
        capsule(center: NSPoint(x: 48, y: 46), width: 68, height: 25, degrees: 35),
        capsule(center: NSPoint(x: 80, y: 26), width: 68, height: 25, degrees: 35)
    ] {
        path.lineWidth = 10
        path.lineJoinStyle = .round
        path.lineCapStyle = .round
        path.stroke()
    }
}

do {
    try save(icon, to: CommandLine.arguments[1])
    try save(glyph, to: CommandLine.arguments[2])
} catch {
    fputs("Could not render Relay mark: \(error.localizedDescription)\n", stderr)
    exit(1)
}
