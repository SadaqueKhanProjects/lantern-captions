import AppKit

@main
enum Icon {
    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for size in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let pixels = size * scale
                let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32)!
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
                let units = CGFloat(pixels) / 1024
                let transform = NSAffineTransform()
                transform.translateX(by: 0, yBy: CGFloat(pixels))
                transform.scaleX(by: units, yBy: -units)
                transform.concat()
                draw()
                NSGraphicsContext.restoreGraphicsState()
                let suffix = scale == 2 ? "@2x" : ""
                let filename = "icon_\(size)x\(size)\(suffix).png"
                try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(filename))
            }
        }
    }

    private static func draw() {
        func color(_ rgb: Int, _ alpha: CGFloat = 1) -> NSColor {
            NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                    blue: CGFloat(rgb & 255) / 255, alpha: alpha)
        }
        func band(_ y: CGFloat, width: CGFloat, height: CGFloat, radius: CGFloat) -> NSBezierPath {
            NSBezierPath(roundedRect: NSRect(x: 512 - width/2, y: y, width: width, height: height),
                         xRadius: radius, yRadius: radius)
        }
        func shade(_ path: NSBezierPath, _ colors: [Int], angle: CGFloat = 90) {
            NSGradient(colors: colors.map { color($0) })!.draw(in: path, angle: angle)
        }
        func glow(_ y: CGFloat, _ radius: CGFloat, _ colors: [NSColor]) {
            let center = NSPoint(x: 512, y: y)
            NSGradient(colors: colors)!.draw(fromCenter: center, radius: 0, toCenter: center,
                                              radius: radius, options: .drawsAfterEndingLocation)
        }

        // Rounded tile and the pool of light behind the paper.
        let tile = band(100, width: 824, height: 824, radius: 186)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -13)
        shadow.shadowBlurRadius = 19
        shadow.shadowColor = color(0x000000, 0.28)
        shadow.set()
        color(0x141a20).setFill()
        tile.fill()
        NSGraphicsContext.restoreGraphicsState()
        shade(tile, [0x2c3f47, 0x192529, 0x10191e])
        tile.addClip()
        glow(463, 410, [color(0xff8418, 0.72), color(0xff7020, 0.23), color(0xff8625, 0)])
        color(0xffffff, 0.14).setStroke()
        tile.lineWidth = 6
        tile.stroke()

        // Hanging loop and silk tassel.
        color(0xffbd64).setStroke()
        let loop = band(176, width: 104, height: 110, radius: 52)
        loop.lineWidth = 19
        loop.stroke()
        let gold = [0xcc6421, 0xffc66d, 0xffeda9, 0xffbf62, 0xbb561b]
        shade(band(697, width: 18, height: 70, radius: 9), gold, angle: 0)
        let silk = NSBezierPath()
        silk.move(to: NSPoint(x: 486, y: 766))
        silk.line(to: NSPoint(x: 538, y: 766))
        silk.line(to: NSPoint(x: 552, y: 843))
        silk.curve(to: NSPoint(x: 472, y: 843), controlPoint1: NSPoint(x: 533, y: 854),
                   controlPoint2: NSPoint(x: 491, y: 854))
        silk.close()
        shade(silk, [0xf94e14, 0xffb541, 0xff6809], angle: 0)
        shade(band(731, width: 62, height: 49, radius: 24), gold, angle: 0)

        // Draw nested paper panels, leaving a narrow curved rib at each join.
        for (width, neck, shadeColor) in [(278.0, 109.0, 0xea4b0c), (190, 73, 0xff7118), (72, 25, 0xffa029)] {
            let panel = NSBezierPath()
            for sign: CGFloat in [-1, 1] {
                let start = NSPoint(x: 512 + sign * neck, y: 474 + sign * 211)
                if sign < 0 { panel.move(to: start) } else { panel.line(to: start) }
                panel.curve(to: NSPoint(x: 512 + sign * neck, y: 474 - sign * 211),
                    controlPoint1: NSPoint(x: 512 + sign * (4 * width - neck) / 3, y: 474 + sign * 170),
                    controlPoint2: NSPoint(x: 512 + sign * (4 * width - neck) / 3, y: 474 - sign * 170))
            }
            panel.close()
            NSGraphicsContext.saveGraphicsState()
            panel.addClip()
            glow(438, 282, [color(0xfff9cb), color(0xffcd52), color(shadeColor)])
            color(0x952406, 0.54).setStroke()
            panel.lineWidth = 20
            panel.stroke()
            NSGraphicsContext.restoreGraphicsState()
        }
        for y: CGFloat in [230, 662] {
            shade(band(y, width: 252, height: 54, radius: 18), gold, angle: 0)
            color(0x6a2803, 0.63).setFill()
            band(y + 32, width: 252, height: 7, radius: 2).fill()
        }
    }
}
