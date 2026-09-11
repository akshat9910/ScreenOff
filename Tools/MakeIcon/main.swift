import AppKit

// Draws the app icon: a dark rounded square with a laptop glyph whose screen is
// unlit. Run by build.sh; skipped silently if anything here fails.

let outputDirectory = CommandLine.arguments.count > 1
    ? URL(fileURLWithPath: CommandLine.arguments[1])
    : URL(fileURLWithPath: "ScreenOff.iconset")

try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

func tinted(_ image: NSImage, _ color: NSColor) -> NSImage {
    let output = NSImage(size: image.size)
    output.lockFocus()
    image.draw(at: .zero, from: .zero, operation: .sourceOver, fraction: 1)
    color.set()
    NSRect(origin: .zero, size: image.size).fill(using: .sourceAtop)
    output.unlockFocus()
    return output
}

func renderIcon(pixels: Int) -> Data? {
    let side = CGFloat(pixels)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // Rounded background with a subtle vertical gradient.
    let inset = side * 0.055
    let plate = NSRect(x: inset, y: inset, width: side - inset * 2, height: side - inset * 2)
    let path = NSBezierPath(roundedRect: plate, xRadius: side * 0.225, yRadius: side * 0.225)
    NSGradient(starting: NSColor(calibratedWhite: 0.22, alpha: 1),
               ending: NSColor(calibratedWhite: 0.07, alpha: 1))?
        .draw(in: path, angle: -90)

    // Laptop glyph, centred, with the screen deliberately dark.
    let configuration = NSImage.SymbolConfiguration(pointSize: side * 0.46, weight: .light)
    if let symbol = NSImage(systemSymbolName: "laptopcomputer", accessibilityDescription: nil)?
        .withSymbolConfiguration(configuration) {
        let glyph = tinted(symbol, NSColor(calibratedWhite: 0.93, alpha: 1))
        let rect = NSRect(x: (side - glyph.size.width) / 2,
                          y: (side - glyph.size.height) / 2,
                          width: glyph.size.width, height: glyph.size.height)
        glyph.draw(in: rect)
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

// Names iconutil expects.
let variants: [(pixels: Int, name: String)] = [
    (16, "icon_16x16.png"), (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"), (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"), (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"), (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"), (1024, "icon_512x512@2x.png"),
]

for variant in variants {
    guard let data = renderIcon(pixels: variant.pixels) else {
        FileHandle.standardError.write("failed to render \(variant.name)\n".data(using: .utf8)!)
        exit(1)
    }
    try? data.write(to: outputDirectory.appendingPathComponent(variant.name))
}
print("iconset written to \(outputDirectory.path)")
