// Draws the app icon and writes Resources/AppIcon.icns.   swift tools/icon.swift
// A traffic signal whose lit lamps are download (amber, down) and upload (green, up).
import AppKit

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let c = NSGraphicsContext.current!.cgContext
    c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a) }

    // Tile on Apple's 1024 grid: 824 square, soft shadow.
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor.black.withAlphaComponent(0.3).cgColor)
    rgb(232, 163, 61).setFill(); tile.fill()
    c.restoreGState()
    NSGradient(starting: rgb(247, 190, 84), ending: rgb(222, 141, 34))!.draw(in: tile, angle: -90)

    // Signal housing with three hoods.
    let housing = NSBezierPath(roundedRect: NSRect(x: 352, y: 176, width: 320, height: 672), xRadius: 104, yRadius: 104)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    rgb(33, 36, 42).setFill(); housing.fill()
    c.restoreGState()
    NSGradient(starting: rgb(52, 56, 64), ending: rgb(28, 30, 35))!.draw(in: housing, angle: -90)

    func lamp(_ y: CGFloat, _ color: NSColor, arrowUp: Bool?) {
        let r = NSRect(x: 422, y: y - 90, width: 180, height: 180)
        let lens = NSBezierPath(ovalIn: r)
        if arrowUp != nil {
            c.saveGState()
            c.setShadow(offset: .zero, blur: 44, color: color.withAlphaComponent(0.75).cgColor)
            color.setFill(); lens.fill()
            c.restoreGState()
        } else { color.setFill(); lens.fill() }
        guard let up = arrowUp else { return }
        let s: CGFloat = up ? 1 : -1, a = NSBezierPath()
        a.move(to: NSPoint(x: 512, y: y - 48 * s)); a.line(to: NSPoint(x: 512, y: y + 46 * s))
        a.move(to: NSPoint(x: 470, y: y + 6 * s)); a.line(to: NSPoint(x: 512, y: y + 48 * s)); a.line(to: NSPoint(x: 554, y: y + 6 * s))
        a.lineWidth = 26; a.lineCapStyle = .round; a.lineJoinStyle = .round
        rgb(28, 30, 35).setStroke(); a.stroke()
    }
    lamp(722, rgb(92, 44, 42), arrowUp: nil)
    lamp(512, rgb(255, 196, 77), arrowUp: false)
    lamp(302, rgb(94, 214, 138), arrowUp: true)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let set = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for s in [16, 32, 128, 256, 512] {
    try draw(s).write(to: set.appendingPathComponent("icon_\(s)x\(s).png"))
    try draw(s * 2).write(to: set.appendingPathComponent("icon_\(s)x\(s)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"]
try p.run(); p.waitUntilExit()
if CommandLine.arguments.count > 1 { try draw(512).write(to: URL(fileURLWithPath: CommandLine.arguments[1])) }
exit(p.terminationStatus)
