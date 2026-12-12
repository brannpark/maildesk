// Draws the app icon and writes Resources/AppIcon.icns. Run from the repo root:
//   swift Scripts/make-icon.swift
//
// An airmail envelope with a striped border in Google's four colours, on a white
// macOS tile. It deliberately does not copy Gmail's "M" logo, which is a Google
// trademark: this is an independent app (see README).
import AppKit

let set = "build/AppIcon.iconset"
let output = "Resources/AppIcon.icns"

func rgb(_ hex: UInt32) -> NSColor {
    NSColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

let red = rgb(0xEA4335)
let blue = rgb(0x4285F4)
let green = rgb(0x34A853)
let yellow = rgb(0xFBBC04)
let flapGray = rgb(0x5F6368)

/// Draws the icon in a 1024×1024 coordinate space (macOS icon grid: 824 pt tile, 100 pt margin).
/// `small` (64 px and less: the Dock's smallest, Notification Center, Finder lists) has a wider
/// border with wider stripes and a heavier flap: at those sizes the large icon's lines thin out.
func drawIcon(small: Bool) {
    // Tile with the soft drop shadow macOS icons carry in their artwork.
    let tileRect = NSRect(x: 100, y: 100, width: 824, height: 824)
    let tile = NSBezierPath(roundedRect: tileRect, xRadius: 185, yRadius: 185)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
    shadow.shadowOffset = NSSize(width: 0, height: -10)
    shadow.shadowBlurRadius = 28
    shadow.set()
    NSColor.white.setFill()
    tile.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: rgb(0xFFFFFF), ending: rgb(0xE9EDF2))!.draw(in: tile, angle: -90)

    // Envelope body, lifted slightly off the tile.
    let env = NSRect(x: 202, y: 292, width: 620, height: 440)
    let body = NSBezierPath(roundedRect: env, xRadius: 44, yRadius: 44)
    NSGraphicsContext.saveGraphicsState()
    let lift = NSShadow()
    lift.shadowColor = NSColor.black.withAlphaComponent(0.18)
    lift.shadowOffset = NSSize(width: 0, height: -8)
    lift.shadowBlurRadius = 18
    lift.set()
    NSColor.white.setFill()
    body.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Airmail border: diagonal stripes in the four colours with white gaps.
    NSGraphicsContext.saveGraphicsState()
    body.addClip()
    let stripe: CGFloat = small ? 64 : 46
    let colors = [red, blue, green, yellow]
    var x = env.minX - env.height
    var i = 0
    while x < env.maxX {
        let p = NSBezierPath()
        p.move(to: NSPoint(x: x, y: env.minY))
        p.line(to: NSPoint(x: x + stripe, y: env.minY))
        p.line(to: NSPoint(x: x + stripe + env.height, y: env.maxY))
        p.line(to: NSPoint(x: x + env.height, y: env.maxY))
        p.close()
        colors[i % colors.count].setFill()
        p.fill()
        x += stripe * 2
        i += 1
    }
    NSGraphicsContext.restoreGraphicsState()

    // Plain paper inside the border. The border is wide enough to stay visible at 16 and 32 px.
    let inner = env.insetBy(dx: small ? 96 : 66, dy: small ? 96 : 66)
    NSColor.white.setFill()
    NSBezierPath(roundedRect: inner, xRadius: 10, yRadius: 10).fill()

    // Flap, in neutral grey.
    let flap = NSBezierPath()
    flap.lineWidth = small ? 40 : 26
    flap.lineCapStyle = .round
    flap.lineJoinStyle = .round
    flap.move(to: NSPoint(x: inner.minX + 30, y: inner.maxY - 26))
    flap.line(to: NSPoint(x: inner.midX, y: inner.midY - 6))
    flap.line(to: NSPoint(x: inner.maxX - 30, y: inner.maxY - 26))
    flapGray.setStroke()
    flap.stroke()
}

try? FileManager.default.removeItem(atPath: set)
try FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true)
let sizes = [
    (16, "16x16"), (32, "16x16@2x"), (32, "32x32"), (64, "32x32@2x"), (128, "128x128"),
    (256, "128x128@2x"), (256, "256x256"), (512, "256x256@2x"), (512, "512x512"), (1024, "512x512@2x"),
]
for (size, name) in sizes {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    context.imageInterpolation = .high
    NSGraphicsContext.current = context
    let scale = CGFloat(size) / 1024
    context.cgContext.scaleBy(x: scale, y: scale)
    drawIcon(small: size <= 64)
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!
        .write(to: URL(fileURLWithPath: "\(set)/icon_\(name).png"))
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", set, "-o", output]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else { fatalError("iconutil failed") }
print("Wrote \(output)")
