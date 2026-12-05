import Cocoa
import CoreGraphics

let size: CGFloat = 1024
let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: Int(size),
    pixelsHigh: Int(size),
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
)!

NSGraphicsContext.saveGraphicsState()
let ctx = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = ctx
let cg = ctx.cgContext

cg.setAllowsAntialiasing(true)
cg.setShouldAntialias(true)
cg.interpolationQuality = .high

let cs = CGColorSpaceCreateDeviceRGB()

// 1. Apple HIG Squircle Canvas (100px inset -> 824x824)
let pad: CGFloat = 100
let iconRect = CGRect(x: pad, y: pad, width: size - pad * 2, height: size - pad * 2)
let cornerRadius: CGFloat = 185
let bgPath = NSBezierPath(roundedRect: iconRect, xRadius: cornerRadius, yRadius: cornerRadius)

// Soft elevation shadow
cg.saveGState()
cg.setShadow(offset: CGSize(width: 0, height: -20), blur: 40, color: NSColor(calibratedWhite: 0, alpha: 0.42).cgColor)
NSColor(calibratedRed: 0.04, green: 0.06, blue: 0.11, alpha: 1.0).setFill()
bgPath.fill()
cg.restoreGState()

// Clip to squircle
cg.saveGState()
bgPath.addClip()

// Deep obsidian-navy base gradient
let bgGrad = CGGradient(
    colorsSpace: cs,
    colors: [
        CGColor(red: 0.08, green: 0.11, blue: 0.19, alpha: 1.0),
        CGColor(red: 0.03, green: 0.05, blue: 0.09, alpha: 1.0)
    ] as CFArray,
    locations: [0.0, 1.0]
)!
cg.drawLinearGradient(bgGrad, start: CGPoint(x: 512, y: size - pad), end: CGPoint(x: 512, y: pad), options: [])

// Subtle prismatic ambient aura behind the two displays
let glowCyan = CGGradient(
    colorsSpace: cs,
    colors: [
        CGColor(red: 0.14, green: 0.78, blue: 0.98, alpha: 0.30),
        CGColor(red: 0.14, green: 0.78, blue: 0.98, alpha: 0.0)
    ] as CFArray,
    locations: [0.0, 1.0]
)!
cg.drawRadialGradient(glowCyan, startCenter: CGPoint(x: 330, y: 600), startRadius: 10, endCenter: CGPoint(x: 330, y: 600), endRadius: 360, options: [])

let glowIndigo = CGGradient(
    colorsSpace: cs,
    colors: [
        CGColor(red: 0.48, green: 0.42, blue: 1.00, alpha: 0.28),
        CGColor(red: 0.48, green: 0.42, blue: 1.00, alpha: 0.0)
    ] as CFArray,
    locations: [0.0, 1.0]
)!
cg.drawRadialGradient(glowIndigo, startCenter: CGPoint(x: 690, y: 420), startRadius: 10, endCenter: CGPoint(x: 690, y: 420), endRadius: 360, options: [])

// Fine inner glass bevel rim
let innerPath = NSBezierPath(roundedRect: iconRect.insetBy(dx: 2.5, dy: 2.5), xRadius: cornerRadius - 2.5, yRadius: cornerRadius - 2.5)
NSColor(calibratedWhite: 1.0, alpha: 0.14).setStroke()
innerPath.lineWidth = 4
innerPath.stroke()

// 2. Back Display (Top-Left — Mac Primary Display)
let leftRect = CGRect(x: 196, y: 448, width: 408, height: 276)
let leftPath = NSBezierPath(roundedRect: leftRect, xRadius: 36, yRadius: 36)

cg.saveGState()
cg.setShadow(offset: CGSize(width: 0, height: -14), blur: 32, color: NSColor(calibratedWhite: 0, alpha: 0.48).cgColor)
NSColor(calibratedRed: 0.11, green: 0.15, blue: 0.25, alpha: 1.0).setFill()
leftPath.fill()
cg.restoreGState()

cg.saveGState()
leftPath.addClip()
let leftGrad = CGGradient(
    colorsSpace: cs,
    colors: [
        CGColor(red: 0.21, green: 0.27, blue: 0.42, alpha: 1.0),
        CGColor(red: 0.10, green: 0.14, blue: 0.22, alpha: 1.0)
    ] as CFArray,
    locations: [0.0, 1.0]
)!
cg.drawLinearGradient(leftGrad, start: CGPoint(x: leftRect.minX, y: leftRect.maxY), end: CGPoint(x: leftRect.maxX, y: leftRect.minY), options: [])

// Subtle minimalist window control dots in top-left of Mac display
for (i, alpha) in [0.42, 0.30, 0.22].enumerated() {
    let dot = NSBezierPath(ovalIn: CGRect(x: leftRect.minX + 34 + CGFloat(i) * 28, y: leftRect.maxY - 46, width: 15, height: 15))
    NSColor(calibratedWhite: 1.0, alpha: CGFloat(alpha)).setFill()
    dot.fill()
}
cg.restoreGState()

NSColor(calibratedWhite: 1.0, alpha: 0.24).setStroke()
leftPath.lineWidth = 4
leftPath.stroke()

// 3. Front Display (Bottom-Right — Extended 4:4:4 Display)
let rightRect = CGRect(x: 420, y: 298, width: 408, height: 276)
let rightPath = NSBezierPath(roundedRect: rightRect, xRadius: 36, yRadius: 36)

cg.saveGState()
cg.setShadow(offset: CGSize(width: 0, height: -20), blur: 44, color: NSColor(calibratedWhite: 0, alpha: 0.62).cgColor)
NSColor(calibratedRed: 0.13, green: 0.18, blue: 0.29, alpha: 0.96).setFill()
rightPath.fill()
cg.restoreGState()

cg.saveGState()
rightPath.addClip()
let rightGrad = CGGradient(
    colorsSpace: cs,
    colors: [
        CGColor(red: 0.25, green: 0.34, blue: 0.52, alpha: 0.96),
        CGColor(red: 0.10, green: 0.14, blue: 0.24, alpha: 0.98)
    ] as CFArray,
    locations: [0.0, 1.0]
)!
cg.drawLinearGradient(rightGrad, start: CGPoint(x: rightRect.minX, y: rightRect.maxY), end: CGPoint(x: rightRect.maxX, y: rightRect.minY), options: [])

// Crisp diagonal glass reflection sheen on front display
let sheen = NSBezierPath()
sheen.move(to: CGPoint(x: rightRect.minX, y: rightRect.maxY))
sheen.line(to: CGPoint(x: rightRect.minX + 260, y: rightRect.maxY))
sheen.line(to: CGPoint(x: rightRect.minX + 120, y: rightRect.minY))
sheen.line(to: CGPoint(x: rightRect.minX, y: rightRect.minY))
sheen.close()
NSColor(calibratedWhite: 1.0, alpha: 0.05).setFill()
sheen.fill()

// 4:4:4 Three-Channel Precision Chroma Bars (Cyan, Indigo, Emerald)
let barX = rightRect.minX + 64
let barSpecs: [(CGFloat, CGFloat, CGColor, CGColor)] = [
    (168, 186, CGColor(red: 0.20, green: 0.90, blue: 0.68, alpha: 1.0), CGColor(red: 0.12, green: 0.78, blue: 0.72, alpha: 1.0)),
    (124, 272, CGColor(red: 0.52, green: 0.56, blue: 1.00, alpha: 1.0), CGColor(red: 0.34, green: 0.46, blue: 0.98, alpha: 1.0)),
    (80,  222, CGColor(red: 0.18, green: 0.86, blue: 0.99, alpha: 1.0), CGColor(red: 0.12, green: 0.68, blue: 0.98, alpha: 1.0))
]
for (dy, w, c1, c2) in barSpecs {
    let r = CGRect(x: barX, y: rightRect.minY + dy, width: w, height: 22)
    let p = NSBezierPath(roundedRect: r, xRadius: 11, yRadius: 11)
    cg.saveGState()
    p.addClip()
    let g = CGGradient(colorsSpace: cs, colors: [c1, c2] as CFArray, locations: [0.0, 1.0])!
    cg.drawLinearGradient(g, start: CGPoint(x: r.minX, y: r.midY), end: CGPoint(x: r.maxX, y: r.midY), options: [])
    cg.restoreGState()
}
cg.restoreGState()

// Crisp gradient rim on front display
cg.saveGState()
NSColor(calibratedWhite: 1.0, alpha: 0.36).setStroke()
rightPath.lineWidth = 5
rightPath.stroke()
cg.restoreGState()

// 4. Luminous Prismatic Bridge Node across the overlap seam (clean geometric light badge)
let badgeCenter = CGPoint(x: 420, y: 512)
let badgeR: CGFloat = 54
let badgeRect = CGRect(x: badgeCenter.x - badgeR, y: badgeCenter.y - badgeR, width: badgeR * 2, height: badgeR * 2)
let badgePath = NSBezierPath(ovalIn: badgeRect)

cg.saveGState()
cg.setShadow(offset: CGSize(width: 0, height: -8), blur: 28, color: NSColor(calibratedRed: 0.22, green: 0.78, blue: 1.0, alpha: 0.65).cgColor)
badgePath.addClip()
let badgeGrad = CGGradient(
    colorsSpace: cs,
    colors: [
        CGColor(red: 0.18, green: 0.86, blue: 0.98, alpha: 1.0),
        CGColor(red: 0.44, green: 0.48, blue: 1.00, alpha: 1.0),
        CGColor(red: 0.20, green: 0.90, blue: 0.68, alpha: 1.0)
    ] as CFArray,
    locations: [0.0, 0.5, 1.0]
)!
cg.drawLinearGradient(badgeGrad, start: CGPoint(x: badgeRect.minX, y: badgeRect.maxY), end: CGPoint(x: badgeRect.maxX, y: badgeRect.minY), options: [])
cg.restoreGState()

// Clean white crisp chevron arrow (→) inside the bridge node
let arrow = NSBezierPath()
arrow.lineWidth = 13
arrow.lineCapStyle = .round
arrow.lineJoinStyle = .round
arrow.move(to: CGPoint(x: badgeCenter.x - 20, y: badgeCenter.y))
arrow.line(to: CGPoint(x: badgeCenter.x + 18, y: badgeCenter.y))
arrow.move(to: CGPoint(x: badgeCenter.x + 4, y: badgeCenter.y + 16))
arrow.line(to: CGPoint(x: badgeCenter.x + 20, y: badgeCenter.y))
arrow.line(to: CGPoint(x: badgeCenter.x + 4, y: badgeCenter.y - 16))
NSColor.white.setStroke()
arrow.stroke()

// Thin bright halo around bridge node
NSColor(calibratedWhite: 1.0, alpha: 0.55).setStroke()
badgePath.lineWidth = 4
badgePath.stroke()

cg.restoreGState()
NSGraphicsContext.restoreGraphicsState()

let outDir = ProcessInfo.processInfo.environment["OUT_DIR"] ?? "."
let pngData = rep.representation(using: .png, properties: [:])!
try pngData.write(to: URL(fileURLWithPath: "\(outDir)/ChromaBridge-1024.png"))
print("Generated refined icon at \(outDir)/ChromaBridge-1024.png")
