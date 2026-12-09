// Prism table chrome preserves AppKit's resizing, sorting and keyboard behavior.
// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit

@MainActor
final class PrismHeaderCell: NSTableHeaderCell {
    override func draw(withFrame rect: NSRect, in view: NSView) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let top = Theme.isLight ? Theme.hex(0xF1F5FC) : Theme.hex(0x303951)
        let bottom = Theme.isLight ? Theme.hex(0xDDE6F4) : Theme.hex(0x222B42)
        ctx.saveGState(); ctx.clip(to: rect)
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [top.cgColor, bottom.cgColor] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(gradient, start: CGPoint(x: rect.minX, y: rect.minY), end: CGPoint(x: rect.minX, y: rect.maxY), options: [])
        }
        if isHighlighted { ctx.setFillColor(Theme.accent.withAlphaComponent(0.09).cgColor); ctx.fill(rect) }
        ctx.setFillColor(Theme.text.withAlphaComponent(0.16).cgColor)
        ctx.fill(CGRect(x: rect.maxX - 0.5, y: rect.minY + 4, width: 0.5, height: max(0, rect.height - 8)))
        ctx.fill(CGRect(x: rect.minX, y: rect.maxY - 0.5, width: rect.width, height: 0.5))
        ctx.restoreGState()
        drawInterior(withFrame: rect.insetBy(dx: 2, dy: 0), in: view)
    }
}

@MainActor
private final class PrismScroller: NSScroller {
    override func draw(_ dirtyRect: NSRect) {
        if scrollerStyle == .overlay { super.draw(dirtyRect); return }
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setFillColor((Theme.isLight ? Theme.hex(0xDFE8F2) : Theme.hex(0x20283B)).cgColor); ctx.fill(bounds)
        let knob = rect(for: .knob)
        let vertical = bounds.height > bounds.width
        let thumb = knob.insetBy(dx: vertical ? 4 : 1, dy: vertical ? 1 : 4)
        guard thumb.width > 0, thumb.height > 0 else { return }
        let path = CGPath(roundedRect: thumb, cornerWidth: 3, cornerHeight: 3, transform: nil)
        ctx.addPath(path); ctx.setFillColor(Theme.textDim.withAlphaComponent(hitPart == .knob ? 0.75 : 0.5).cgColor); ctx.fillPath()
        ctx.addPath(path); ctx.setStrokeColor(Theme.ink(0.18).cgColor); ctx.setLineWidth(0.5); ctx.strokePath()
    }
}

@MainActor
private final class PrismScrollCorner: NSView {
    override func draw(_ dirtyRect: NSRect) {
        (Theme.isLight ? Theme.hex(0xDDE6F4) : Theme.hex(0x222B42)).setFill(); bounds.fill()
    }
}

extension Prism {
    static func installScrollers(in scroll: NSScrollView) {
        guard Theme.activeStyle == .prism else { return }
        if let table = scroll.documentView as? NSTableView, !(table.cornerView is PrismScrollCorner) {
            table.cornerView = PrismScrollCorner()
        }
        func replacement(_ old: NSScroller?, vertical: Bool) -> NSScroller? {
            guard let old, !(old is PrismScroller) else { return nil }
            let next = PrismScroller(frame: vertical ? CGRect(x: 0, y: 0, width: 15, height: 100) : CGRect(x: 0, y: 0, width: 100, height: 15))
            next.controlSize = old.controlSize; next.knobStyle = old.knobStyle
            return next
        }
        if scroll.hasVerticalScroller, let next = replacement(scroll.verticalScroller, vertical: true) { scroll.verticalScroller = next }
        if scroll.hasHorizontalScroller, let next = replacement(scroll.horizontalScroller, vertical: false) { scroll.horizontalScroller = next }
    }
}
