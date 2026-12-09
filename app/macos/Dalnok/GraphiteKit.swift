// Graphite's quiet digital surfaces: calibrated marks and live telemetry, without console furniture.
// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit

@MainActor
enum Graphite {
    static let signal = Theme.hex(0xA6D2BE)
    static func card(_ ctx: CGContext, _ rect: CGRect, accent: NSColor, dimmed: Bool) {
        let r = rect.insetBy(dx: 0.5, dy: 0.5)
        let path = CGPath(roundedRect: r, cornerWidth: 7, cornerHeight: 7, transform: nil)
        ctx.saveGState(); ctx.addPath(path); ctx.clip()
        ctx.setFillColor(Theme.hex(0x202329).cgColor); ctx.fill(r)
        ctx.setFillColor(Theme.hex(0x272B32).cgColor)
        ctx.fill(CGRect(x: r.minX, y: r.maxY - 29, width: r.width, height: 29))
        ctx.setFillColor(accent.withAlphaComponent(dimmed ? 0.22 : 0.75).cgColor)
        ctx.fill(CGRect(x: r.minX, y: r.maxY - 29, width: 3, height: 29))
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.055).cgColor)
        ctx.fill(CGRect(x: r.minX, y: r.maxY - 29, width: r.width, height: 0.5))
        ctx.restoreGState()
        ctx.addPath(path); ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.10).cgColor)
        ctx.setLineWidth(1); ctx.strokePath()
    }
    static func well(_ ctx: CGContext, _ rect: CGRect, radius: CGFloat = 4) {
        let path = CGPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.addPath(path); ctx.setFillColor(Theme.hex(0x101419).cgColor); ctx.fillPath()
        ctx.addPath(path); ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.09).cgColor)
        ctx.setLineWidth(1); ctx.strokePath()
    }
    static func dial(_ ctx: CGContext, center: CGPoint, radius: CGFloat, angle: CGFloat) {
        let r = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        ctx.setFillColor(Theme.hex(0x303640).cgColor); ctx.fillEllipse(in: r)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.12).cgColor); ctx.setLineWidth(0.75); ctx.strokeEllipse(in: r)
        ctx.setStrokeColor(Theme.text.cgColor); ctx.setLineWidth(1.5); ctx.setLineCap(.round)
        ctx.move(to: Faceplate.point(center, radius * 0.40, angle)); ctx.addLine(to: Faceplate.point(center, radius * 0.82, angle))
        ctx.strokePath(); ctx.setLineCap(.butt)
    }
    static func text(_ string: String, in rect: CGRect, size: CGFloat, color: NSColor, align: NSTextAlignment = .left, weight: NSFont.Weight = .medium) {
        let p = NSMutableParagraphStyle(); p.alignment = align; p.lineBreakMode = .byTruncatingTail
        (string as NSString).draw(in: rect, withAttributes: [.font: Theme.mono(size, weight), .foregroundColor: color, .paragraphStyle: p])
    }
}
