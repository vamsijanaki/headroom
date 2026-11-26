// Renders the Headroom app icon at 1024 px. Usage: swift scripts/make-icon.swift out.png
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext

// macOS icon grid: 824 px rounded square centred in 1024.
let inset: CGFloat = 100
let rect = CGRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset)
let path = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)

// Soft drop shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 30, color: NSColor.black.withAlphaComponent(0.35).cgColor)
NSColor.black.setFill(); path.fill()
ctx.restoreGState()

// Background gradient: deep indigo to teal
path.addClip()
let gradient = NSGradient(colors: [NSColor(srgbRed: 0.16, green: 0.20, blue: 0.55, alpha: 1),
                                   NSColor(srgbRed: 0.10, green: 0.55, blue: 0.75, alpha: 1),
                                   NSColor(srgbRed: 0.25, green: 0.85, blue: 0.75, alpha: 1)])!
gradient.draw(in: rect, angle: 60)

// Capacity bars: a skyline of stacked bars with lots of headroom above them
let barColors: [NSColor] = [.white.withAlphaComponent(0.95), .white.withAlphaComponent(0.8), .white.withAlphaComponent(0.65), .white.withAlphaComponent(0.5)]
let heights: [CGFloat] = [250, 330, 190, 120]
let barW: CGFloat = 110, gap: CGFloat = 40
let totalW = CGFloat(heights.count) * barW + CGFloat(heights.count - 1) * gap
var x = (size - totalW) / 2
let baseY: CGFloat = 250
for (i, h) in heights.enumerated() {
    let r = CGRect(x: x, y: baseY, width: barW, height: h)
    barColors[i].setFill()
    NSBezierPath(roundedRect: r, xRadius: 26, yRadius: 26).fill()
    x += barW + gap
}
// Dashed "headroom" line with an up arrow
let lineY: CGFloat = 700
let dash = NSBezierPath()
dash.move(to: NSPoint(x: (size - totalW) / 2, y: lineY))
dash.line(to: NSPoint(x: (size + totalW) / 2, y: lineY))
dash.lineWidth = 18
dash.lineCapStyle = .round
dash.setLineDash([2, 44], count: 2, phase: 0)
NSColor.white.withAlphaComponent(0.9).setStroke()
dash.stroke()
if let arrow = NSImage(systemSymbolName: "arrow.up", accessibilityDescription: nil)?
    .withSymbolConfiguration(.init(pointSize: 150, weight: .heavy)) {
    let tinted = NSImage(size: arrow.size, flipped: false) { r in
        arrow.draw(in: r); NSColor.white.set(); r.fill(using: .sourceAtop); return true
    }
    let aw = tinted.size.width, ah = tinted.size.height
    tinted.draw(in: CGRect(x: (size - aw) / 2 + 95, y: 460, width: aw, height: ah))
}
image.unlockFocus()

let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
