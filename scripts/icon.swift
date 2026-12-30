import AppKit
// Draws the app icon: one line of thought with a second branching off it.
// Usage: swift icon.swift <iconset folder> for the Mac, or swift icon.swift --phone <png> for the iPhone.

/// The iPhone's icon fills its square and has no transparency, because iOS rounds the corners itself.
func draw(pixels: Int, fillsSquare: Bool, to url: URL) throws {
    let size = CGFloat(pixels)
    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                                 hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
    let unit = size / 100
    NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1).setFill()
    if fillsSquare {
        NSRect(x: 0, y: 0, width: size, height: size).fill()
        // The Mac's icon has a margin of 10 on each side; without it the lines grow to match.
        let grow = NSAffineTransform()
        grow.translateX(by: size / 2, yBy: size / 2)
        grow.scale(by: 1.25)
        grow.translateX(by: -size / 2, yBy: -size / 2)
        grow.concat()
    } else {
        NSBezierPath(roundedRect: NSRect(x: 10 * unit, y: 10 * unit, width: 80 * unit, height: 80 * unit), xRadius: 18 * unit, yRadius: 18 * unit).fill()
    }
    func stroke(_ color: NSColor, _ draw: (NSBezierPath) -> Void) {
        let path = NSBezierPath()
        path.lineWidth = 6.5 * unit
        path.lineCapStyle = .round
        draw(path)
        color.setStroke()
        path.stroke()
    }
    stroke(NSColor(srgbRed: 0.5, green: 0.69, blue: 1, alpha: 1)) {
        $0.move(to: NSPoint(x: 40 * unit, y: 40 * unit))
        $0.curve(to: NSPoint(x: 63 * unit, y: 70 * unit), controlPoint1: NSPoint(x: 40 * unit, y: 58 * unit), controlPoint2: NSPoint(x: 63 * unit, y: 50 * unit))
    }
    stroke(NSColor(srgbRed: 0.92, green: 0.92, blue: 0.91, alpha: 1)) {
        $0.move(to: NSPoint(x: 40 * unit, y: 29 * unit))
        $0.line(to: NSPoint(x: 40 * unit, y: 71 * unit))
    }
    var data = image.representation(using: .png, properties: [:])!
    if fillsSquare {
        let opaque = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        opaque.draw(image.cgImage!, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        data = NSBitmapImageRep(cgImage: opaque.makeImage()!).representation(using: .png, properties: [:])!
    }
    try data.write(to: url)
}

if CommandLine.arguments[1] == "--phone" {
    try draw(pixels: 1024, fillsSquare: true, to: URL(fileURLWithPath: CommandLine.arguments[2]))
} else {
    let folder = URL(fileURLWithPath: CommandLine.arguments[1])
    for points in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            try draw(pixels: points * scale, fillsSquare: false, to: folder.appendingPathComponent("icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
        }
    }
}
