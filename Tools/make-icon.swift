// Usage: make-icon <output.iconset>
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func render(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let scale = CGFloat(pixels) / 1024
    NSGraphicsContext.current!.cgContext.scaleBy(x: scale, y: scale)
    let body = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(starting: NSColor(white: 0.23, alpha: 1), ending: NSColor(white: 0.08, alpha: 1))!.draw(in: body, angle: -90)
    func bar(_ rect: NSRect, _ color: NSColor) {
        color.setFill()
        let radius = min(rect.width, rect.height) / 2
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }
    bar(NSRect(x: 270, y: 560, width: 44, height: 200), NSColor(srgbRed: 0.94, green: 0.41, blue: 0.41, alpha: 1))
    bar(NSRect(x: 360, y: 632, width: 380, height: 56), NSColor(white: 1, alpha: 0.85))
    bar(NSRect(x: 270, y: 440, width: 470, height: 56), NSColor(white: 1, alpha: 0.35))
    bar(NSRect(x: 270, y: 300, width: 300, height: 56), NSColor(white: 1, alpha: 0.35))
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try render(size).write(to: output.appending(path: "icon_\(size)x\(size).png"))
    try render(size * 2).write(to: output.appending(path: "icon_\(size)x\(size)@2x.png"))
}
