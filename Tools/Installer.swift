import AppKit

// Coordinates in points, origin at the top left, matching Finder icon positions.
func render(_ scale: Int) -> NSBitmapImageRep {
    let size = NSSize(width: 640, height: 380)
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 640 * scale, pixelsHigh: 380 * scale,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let graphics = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = graphics
    graphics.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    let teal = NSColor(srgbRed: 0.02, green: 0.43, blue: 0.37, alpha: 1)
    let mint = NSColor(srgbRed: 0.86, green: 0.96, blue: 0.93, alpha: 1)
    NSGradient(starting: .white, ending: mint)!.draw(in: NSRect(origin: .zero, size: size), angle: -90)

    // Curved edges of an open book.
    for side in [0, 640] {
        let x = CGFloat(side)
        let sign: CGFloat = side == 0 ? 1 : -1
        for i in 0...2 {
            let h = CGFloat(95 - i * 21)
            let page = NSBezierPath()
            page.move(to: NSPoint(x: x, y: 0))
            page.line(to: NSPoint(x: x, y: h))
            page.curve(to: NSPoint(x: 320, y: 0), controlPoint1: NSPoint(x: x + 105 * sign, y: h),
                       controlPoint2: NSPoint(x: x + 210 * sign, y: h - 8))
            teal.withAlphaComponent(0.065).setFill()
            page.fill()
        }
    }
    func label(_ text: String, top: CGFloat, font: NSFont, color: NSColor) {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let bounds = text.size(withAttributes: attributes)
        text.draw(at: NSPoint(x: (640 - bounds.width) / 2, y: 380 - top - bounds.height), withAttributes: attributes)
    }
    label("柚读  YuReader", top: 40, font: .systemFont(ofSize: 28, weight: .bold),
          color: NSColor(srgbRed: 0.04, green: 0.24, blue: 0.22, alpha: 1))
    label("将左侧应用拖到右侧「应用程序」文件夹", top: 89,
          font: .systemFont(ofSize: 16, weight: .medium), color: teal)
    let arrow = NSBezierPath()
    arrow.lineWidth = 5
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    arrow.move(to: NSPoint(x: 282, y: 170))
    arrow.line(to: NSPoint(x: 358, y: 170))
    arrow.move(to: NSPoint(x: 341, y: 187))
    arrow.line(to: NSPoint(x: 358, y: 170))
    arrow.line(to: NSPoint(x: 341, y: 153))
    teal.setStroke()
    arrow.stroke()
    bitmap.size = size
    return bitmap
}

let image = NSImage(size: NSSize(width: 640, height: 380))
for scale in 1...2 { image.addRepresentation(render(scale)) }
try image.tiffRepresentation!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
