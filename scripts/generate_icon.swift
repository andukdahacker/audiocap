import AppKit

// Renders a 1024×1024 PNG app-icon glyph: a rounded "squircle-ish" tile with a
// blue→indigo gradient and a white waveform. Usage: swift generate_icon.swift out.png
let size = 1024.0
let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"

let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext

let pad = size * 0.085
let rect = CGRect(x: pad, y: pad, width: size - 2 * pad, height: size - 2 * pad)
let radius = (size - 2 * pad) * 0.235
let tile = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

ctx.saveGState()
ctx.addPath(tile)
ctx.clip()
let colors = [
    NSColor(srgbRed: 0.36, green: 0.31, blue: 0.90, alpha: 1).cgColor,
    NSColor(srgbRed: 0.10, green: 0.60, blue: 0.95, alpha: 1).cgColor
] as CFArray
let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
ctx.drawLinearGradient(grad,
                       start: CGPoint(x: rect.minX, y: rect.maxY),
                       end: CGPoint(x: rect.maxX, y: rect.minY),
                       options: [])

// Waveform bars.
let heights: [Double] = [0.20, 0.40, 0.64, 0.44, 0.78, 0.34, 0.52, 0.24]
let n = heights.count
let barW = size * 0.050
let gap = size * 0.033
let totalW = Double(n) * barW + Double(n - 1) * gap
var x = (size - totalW) / 2
NSColor.white.withAlphaComponent(0.96).setFill()
for h in heights {
    let bh = size * h
    let bar = NSRect(x: x, y: (size - bh) / 2, width: barW, height: bh)
    NSBezierPath(roundedRect: bar, xRadius: barW / 2, yRadius: barW / 2).fill()
    x += barW + gap
}
ctx.restoreGState()

img.unlockFocus()

guard let tiff = img.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write(Data("icon render failed\n".utf8))
    exit(1)
}
try! png.write(to: URL(fileURLWithPath: outPath))
