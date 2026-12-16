import AppKit

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let ctx = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = ctx
        ctx.cgContext.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        let bg = NSBezierPath(roundedRect: NSRect(x: 90, y: 90, width: 844, height: 844), xRadius: 195, yRadius: 195)
        let top = NSColor(srgbRed: 0.06, green: 0.71, blue: 0.59, alpha: 1)
        let bottom = NSColor(srgbRed: 0.0, green: 0.21, blue: 0.27, alpha: 1)
        NSGradient(starting: bottom, ending: top)!.draw(in: bg, angle: 75)
        NSColor.white.setStroke()
        let ring = NSBezierPath()
        ring.appendArc(withCenter: NSPoint(x: 512, y: 485), radius: 273, startAngle: 224, endAngle: -44, clockwise: true)
        ring.lineWidth = 72
        ring.lineCapStyle = .round
        ring.stroke()
        NSColor(srgbRed: 0.64, green: 1, blue: 0.76, alpha: 1).setStroke()
        let tick = NSBezierPath()
        tick.move(to: NSPoint(x: 512, y: 485))
        tick.line(to: NSPoint(x: 641, y: 610))
        tick.lineWidth = 60
        tick.lineCapStyle = .round
        tick.stroke()
        NSColor.white.setFill()
        NSBezierPath(ovalIn: NSRect(x: 452, y: 425, width: 120, height: 120)).fill()
        NSBezierPath(roundedRect: NSRect(x: 393, y: 262, width: 238, height: 56), xRadius: 28, yRadius: 28).fill()
        NSGraphicsContext.current = nil
        let suffix = scale == 1 ? "" : "@2x"
        let url = URL(fileURLWithPath: ".build/Guard.iconset/icon_\(size)x\(size)\(suffix).png")
        try rep.representation(using: .png, properties: [:])!.write(to: url)
    }
}
