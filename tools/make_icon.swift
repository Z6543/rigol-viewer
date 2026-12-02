// Renders the app icon into an .iconset folder: swift tools/make_icon.swift <out.iconset>
import AppKit

let outDir = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

func render(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)

    // Standard macOS icon body: 824 pt rounded square centred on a 1024 canvas.
    let body = NSRect(x: 100, y: 100, width: 824, height: 824)
    let shape = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
    NSGradient(
        starting: NSColor(calibratedRed: 0.20, green: 0.23, blue: 0.29, alpha: 1),
        ending: NSColor(calibratedRed: 0.04, green: 0.05, blue: 0.07, alpha: 1)
    )!.draw(in: shape, angle: -90)
    shape.addClip()

    let screen = body.insetBy(dx: 80, dy: 120)
    let grid = NSBezierPath()
    grid.lineWidth = 5
    for i in 0...8 {
        let x = screen.minX + screen.width * CGFloat(i) / 8
        grid.move(to: NSPoint(x: x, y: screen.minY))
        grid.line(to: NSPoint(x: x, y: screen.maxY))
    }
    for i in 0...6 {
        let y = screen.minY + screen.height * CGFloat(i) / 6
        grid.move(to: NSPoint(x: screen.minX, y: y))
        grid.line(to: NSPoint(x: screen.maxX, y: y))
    }
    NSColor(white: 1, alpha: 0.13).setStroke()
    grid.stroke()

    func trace(phase: CGFloat, amplitude: CGFloat, cycles: CGFloat, color: NSColor) {
        let path = NSBezierPath()
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        for i in 0...240 {
            let t = CGFloat(i) / 240
            let point = NSPoint(
                x: screen.minX + t * screen.width,
                y: screen.midY + sin(t * .pi * 2 * cycles + phase) * screen.height * amplitude
            )
            if i == 0 { path.move(to: point) } else { path.line(to: point) }
        }
        path.lineWidth = 64
        color.withAlphaComponent(0.18).setStroke()
        path.stroke()
        path.lineWidth = 26
        color.setStroke()
        path.stroke()
    }
    trace(phase: .pi / 2, amplitude: 0.16, cycles: 3, color: NSColor(calibratedRed: 0.1, green: 0.85, blue: 1, alpha: 1))
    trace(phase: 0, amplitude: 0.33, cycles: 2, color: NSColor(calibratedRed: 1, green: 0.86, blue: 0.1, alpha: 1))

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for points in [16, 32, 128, 256, 512] {
    try render(pixels: points).write(to: outDir.appendingPathComponent("icon_\(points)x\(points).png"))
    try render(pixels: points * 2).write(to: outDir.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
