import AppKit
let size = 1024.0
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext
// background: deep navy gradient
let colors = [NSColor(red: 0.05, green: 0.07, blue: 0.13, alpha: 1).cgColor, NSColor(red: 0.10, green: 0.13, blue: 0.24, alpha: 1).cgColor] as CFArray
let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: size), end: CGPoint(x: 0, y: 0), options: [])
let c = CGPoint(x: size / 2, y: 340)
// radio arcs
ctx.setLineCap(.round)
for (i, r) in [180.0, 290.0, 400.0].enumerated() {
    ctx.setStrokeColor(NSColor(red: 1.0, green: 0.58, blue: 0.15, alpha: 1.0 - Double(i) * 0.25).cgColor)
    ctx.setLineWidth(54 - Double(i) * 8)
    ctx.addArc(center: c, radius: r, startAngle: .pi * 0.22, endAngle: .pi * 0.78, clockwise: false)
    ctx.strokePath()
}
// eye
let eye = CGMutablePath()
eye.move(to: CGPoint(x: c.x - 200, y: c.y))
eye.addQuadCurve(to: CGPoint(x: c.x + 200, y: c.y), control: CGPoint(x: c.x, y: c.y + 190))
eye.addQuadCurve(to: CGPoint(x: c.x - 200, y: c.y), control: CGPoint(x: c.x, y: c.y - 190))
ctx.addPath(eye)
ctx.setFillColor(NSColor.white.cgColor)
ctx.fillPath()
ctx.setFillColor(NSColor(red: 0.95, green: 0.25, blue: 0.2, alpha: 1).cgColor)
ctx.fillEllipse(in: CGRect(x: c.x - 70, y: c.y - 70, width: 140, height: 140))
ctx.setFillColor(NSColor(red: 0.05, green: 0.07, blue: 0.13, alpha: 1).cgColor)
ctx.fillEllipse(in: CGRect(x: c.x - 30, y: c.y - 30, width: 60, height: 60))
img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
let png = rep.representation(using: .png, properties: [:])!
try! png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
