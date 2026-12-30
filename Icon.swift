// @repo-map: Generates the PowerWatch icon at all macOS resolutions.
import AppKit

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                     samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0)!
        let context = NSGraphicsContext(bitmapImageRep: image)!
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: CGFloat(pixels) / 100, y: CGFloat(pixels) / 100)
        let tile = NSBezierPath(roundedRect: NSRect(x: 8, y: 8, width: 84, height: 84), xRadius: 19, yRadius: 19)
        NSGradient(starting: NSColor(srgbRed: 0.09, green: 0.23, blue: 0.26, alpha: 1),
                   ending: NSColor(srgbRed: 0.04, green: 0.09, blue: 0.13, alpha: 1))!.draw(in: tile, angle: -90)
        let trace = NSBezierPath()
        trace.move(to: NSPoint(x: 21, y: 49))
        for (x, y) in [(35,49),(44,72),(55,28),(64,49),(79,49)] {
            trace.line(to: NSPoint(x: x, y: y))
        }
        trace.lineJoinStyle = .round
        trace.lineCapStyle = .round
        trace.lineWidth = 6
        NSColor(srgbRed: 0.49, green: 0.95, blue: 0.80, alpha: 1).setStroke()
        trace.stroke()
        context.flushGraphics()
        NSGraphicsContext.current = nil
        let path = ".build/PowerWatch.iconset/icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    }
}
