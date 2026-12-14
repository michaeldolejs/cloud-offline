import AppKit
let out = CommandLine.arguments[1]
func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px), inset = s * 0.1, r = NSRect(x: inset, y: inset, width: s - 2*inset, height: s - 2*inset)
    let path = NSBezierPath(roundedRect: r, xRadius: r.width * 0.225, yRadius: r.width * 0.225)
    NSGradient(starting: NSColor(white: 0.98, alpha: 1), ending: NSColor(white: 0.84, alpha: 1))!.draw(in: path, angle: -90)
    NSColor(white: 0, alpha: 0.12).setStroke(); path.lineWidth = max(1, s * 0.004); path.stroke()
    func sym(_ name: String, _ pt: CGFloat, _ colors: [NSColor], _ cx: CGFloat, _ cy: CGFloat) {
        let cfg = NSImage.SymbolConfiguration(pointSize: pt, weight: .regular).applying(.init(paletteColors: colors))
        guard let im = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) else { return }
        let z = im.size
        im.draw(in: NSRect(x: cx - z.width/2, y: cy - z.height/2, width: z.width, height: z.height))
    }
    sym("internaldrive", s * 0.40, [NSColor(white: 0.32, alpha: 1)], s * 0.47, s * 0.53)
    let pc = NSPoint(x: s * 0.68, y: s * 0.33), pr = s * 0.15
    NSColor(white: 0.97, alpha: 1).setFill(); NSBezierPath(ovalIn: NSRect(x: pc.x - pr*1.12, y: pc.y - pr*1.12, width: pr*2.24, height: pr*2.24)).fill()
    NSColor(white: 0.75, alpha: 1).setFill(); NSBezierPath(ovalIn: NSRect(x: pc.x - pr, y: pc.y - pr, width: pr*2, height: pr*2)).fill()
    let wedge = NSBezierPath(); wedge.move(to: pc)
    wedge.appendArc(withCenter: pc, radius: pr, startAngle: 90, endAngle: -30, clockwise: true); wedge.close()
    NSColor(red: 0.18, green: 0.47, blue: 0.95, alpha: 1).setFill(); wedge.fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
for (name, px) in [("16x16",16),("16x16@2x",32),("32x32",32),("32x32@2x",64),("128x128",128),("128x128@2x",256),("256x256",256),("256x256@2x",512),("512x512",512),("512x512@2x",1024)] {
    try! render(px).write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
