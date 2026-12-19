import AppKit

private func ink(_ hex: UInt32, opacity: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
            green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: opacity)
}

private extension NSBezierPath {
    func move(_ x: CGFloat, _ y: CGFloat) {
        move(to: NSPoint(x: x, y: y))
    }

    func line(_ x: CGFloat, _ y: CGFloat) {
        line(to: NSPoint(x: x, y: y))
    }

    func curve(_ x: CGFloat, _ y: CGFloat,
               _ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) {
        curve(to: NSPoint(x: x, y: y),
              controlPoint1: NSPoint(x: x1, y: y1), controlPoint2: NSPoint(x: x2, y: y2))
    }

    func fill(_ hex: UInt32, opacity: CGFloat = 1) {
        ink(hex, opacity: opacity).setFill()
        fill()
    }

    func shade(_ top: UInt32, _ bottom: UInt32, angle: CGFloat = -90) {
        NSGradient(starting: ink(top), ending: ink(bottom))?.draw(in: self, angle: angle)
    }
}

private struct Artwork {
    let context: CGContext

    func draw() {
        let tile = NSBezierPath(roundedRect: NSRect(x: 80, y: 86, width: 864, height: 864),
                                xRadius: 212, yRadius: 212)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -11), blur: 19,
                          color: ink(0x103F42, opacity: 0.19).cgColor)
        tile.fill(0xC3DFDB)
        context.restoreGState()
        tile.shade(0xFAFFFE, 0xCDECE8, angle: -68)
        tile.lineWidth = 3
        ink(0xFFFFFF, opacity: 0.78).setStroke()
        tile.stroke()

        openRind()
    }

    func leaf(_ x: CGFloat, _ y: CGFloat) {
        let path = NSBezierPath()
        path.move(x, y)
        path.curve(x + 159, y + 64, x + 21, y + 65, x + 94, y + 91)
        path.curve(x, y, x + 120, y + 10, x + 57, y - 17)
        path.close()
        path.shade(0x35A69B, 0x197B79, angle: -50)
    }

    func pulp(x: CGFloat, y: CGFloat, angle: CGFloat, length: CGFloat, width: CGFloat) {
        context.saveGState()
        context.translateBy(x: x, y: y)
        context.rotate(by: angle * .pi / 180)
        let path = NSBezierPath()
        path.move(0, 0)
        path.curve(length - width * 0.45, width * 0.52,
                   length * 0.23, width * 0.22, length * 0.61, width * 0.53)
        path.curve(length - width * 0.45, -width * 0.52,
                   length + width * 0.18, width * 0.48, length + width * 0.18, -width * 0.48)
        path.curve(0, 0, length * 0.61, -width * 0.53, length * 0.23, -width * 0.22)
        path.close()
        path.fill(0xF5AA4D)
        context.restoreGState()
    }

    func openRind() {
        let rind = NSBezierPath()
        rind.move(514, 720)
        rind.curve(323, 522, 410, 689, 347, 624)
        rind.line(288, 522)
        rind.curve(514, 720, 317, 635, 410, 706)
        rind.close()
        rind.shade(0x37A69B, 0x187575)

        leaf(510, 719)
        pulp(x: 476, y: 542, angle: 140, length: 92, width: 36)
        pulp(x: 499, y: 553, angle: 102, length: 110, width: 42)
        pulp(x: 518, y: 543, angle: 62, length: 117, width: 43)
        pulp(x: 536, y: 524, angle: 24, length: 112, width: 41)

        book { path in
            path.move(500, 277)
            path.curve(244, 352, 424, 324, 337, 346)
            path.curve(227, 372, 232, 353, 227, 361)
            path.line(227, 515)
            path.curve(247, 532, 227, 526, 236, 533)
            path.curve(500, 431, 341, 528, 428, 497)
            path.close()
        } paint: { page, _ in
            page.shade(0x319C94, 0x1B666C)
        }

        book { path in
            path.move(500, 313)
            path.curve(271, 379, 422, 362, 345, 376)
            path.curve(256, 396, 261, 380, 256, 386)
            path.line(256, 545)
            path.curve(276, 563, 256, 556, 265, 564)
            path.curve(500, 455, 359, 556, 444, 519)
            path.close()
        } paint: { page, right in
            page.shade(0xFFFFFF, right ? 0xC4E6E1 : 0xE0F4F0)
        }
    }

    func book(_ shape: (NSBezierPath) -> Void, paint: (NSBezierPath, Bool) -> Void) {
        let page = NSBezierPath()
        shape(page)
        paint(page, false)
        context.saveGState()
        context.translateBy(x: 1024, y: 0)
        context.scaleBy(x: -1, y: 1)
        paint(page, true)
        context.restoreGState()
    }
}

private func render(pixels:Int) throws -> Data {
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil, pixelsWide:pixels, pixelsHigh:pixels,
        bitsPerSample:8, samplesPerPixel:4, hasAlpha:true, isPlanar:false,
        colorSpaceName:.deviceRGB, bytesPerRow:0, bitsPerPixel:0),
        let graphics = NSGraphicsContext(bitmapImageRep:bitmap) else { throw IconError.bitmap }
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = graphics
    graphics.cgContext.clear(CGRect(x: 0, y: 0, width: pixels, height: pixels))
    let scale = CGFloat(pixels) / 1024
    graphics.cgContext.scaleBy(x:scale,y:scale)
    Artwork(context: graphics.cgContext).draw()
    guard let png = bitmap.representation(using:.png,properties:[:]) else { throw IconError.png }
    return png
}

private enum IconError: Error { case bitmap, png }
let dir = URL(fileURLWithPath:CommandLine.arguments.dropFirst().first ?? "build/Reader.iconset")
try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
for side in [16,32,128,256,512] {
    for factor in [1,2] {
        let name = "icon_\(side)x\(side)" + (factor == 2 ? "@2x" : "") + ".png"
        try render(pixels:side*factor).write(to:dir.appendingPathComponent(name),options:.atomic)
    }
}
