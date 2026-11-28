// app icon png. glyph is "boundary" by M. Oki Orlando (Noun Project), CC BY 3.0
// usage: swift scripts/make-icon.swift support/boundary-glyph.svg support/AppIcon-1024.png
import AppKit
let args = CommandLine.arguments
guard let glyph = NSImage(contentsOfFile: args[1]) else { fatalError("no glyph") }
let s: CGFloat = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
// apple icon grid, 824 tile in 1024
let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
let path = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)
NSGradient(starting: NSColor(red: 0.20, green: 0.42, blue: 0.40, alpha: 1),
           ending: NSColor(red: 0.08, green: 0.20, blue: 0.24, alpha: 1))!.draw(in: path, angle: -90)
// tint the glyph white
let g = NSRect(x: 252, y: 252, width: 520, height: 520)
let tinted = NSImage(size: g.size, flipped: false) { r in
    glyph.draw(in: r)
    NSColor.white.set()
    r.fill(using: .sourceAtop)
    return true
}
tinted.draw(in: g)
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
