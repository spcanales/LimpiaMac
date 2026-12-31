import AppKit

let directory = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let transform = NSAffineTransform()
        transform.scale(by: CGFloat(pixels) / 512)
        transform.concat()
        let tile = NSBezierPath(roundedRect: NSRect(x: 28, y: 28, width: 456, height: 456), xRadius: 104, yRadius: 104)
        NSGradient(starting: NSColor(red: 0.22, green: 0.39, blue: 0.31, alpha: 1),
                   ending: NSColor(red: 0.10, green: 0.18, blue: 0.14, alpha: 1))!.draw(in: tile, angle: -65)
        NSColor(red: 0.95, green: 0.95, blue: 0.87, alpha: 1).setFill()
        let leaf = NSBezierPath()
        leaf.move(to: NSPoint(x: 147, y: 159))
        leaf.curve(to: NSPoint(x: 366, y: 352), controlPoint1: NSPoint(x: 107, y: 320), controlPoint2: NSPoint(x: 266, y: 294))
        leaf.curve(to: NSPoint(x: 147, y: 159), controlPoint1: NSPoint(x: 397, y: 152), controlPoint2: NSPoint(x: 236, y: 128))
        leaf.fill()
        NSColor(red: 0.22, green: 0.39, blue: 0.31, alpha: 1).setStroke()
        let vein = NSBezierPath()
        vein.move(to: NSPoint(x: 136, y: 138))
        vein.curve(to: NSPoint(x: 323, y: 297), controlPoint1: NSPoint(x: 228, y: 213), controlPoint2: NSPoint(x: 241, y: 214))
        vein.lineWidth = 13; vein.lineCapStyle = .round; vein.stroke()
        NSColor(red: 0.91, green: 0.53, blue: 0.35, alpha: 1).setFill()
        let star = NSBezierPath()
        star.move(to: NSPoint(x: 161, y: 386)); star.line(to: NSPoint(x: 172, y: 360))
        star.line(to: NSPoint(x: 198, y: 349)); star.line(to: NSPoint(x: 172, y: 338))
        star.line(to: NSPoint(x: 161, y: 312)); star.line(to: NSPoint(x: 150, y: 338))
        star.line(to: NSPoint(x: 124, y: 349)); star.line(to: NSPoint(x: 150, y: 360))
        star.close(); star.fill()
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        let output = directory.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
        try bitmap.representation(using: .png, properties: [:])!.write(to: output)
    }
}
