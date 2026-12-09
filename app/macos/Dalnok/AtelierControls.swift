// Ink, paper and brass for AppKit controls. Tracking, focus and scroll geometry stay with AppKit.
// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit

@MainActor
private final class AtelierScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        // Overlays must preserve the system's transient visibility and expanding hit area.
        guard scrollerStyle == .legacy, let ctx = NSGraphicsContext.current?.cgContext else {
            super.draw(dirtyRect)
            return
        }
        let vertical = bounds.height > bounds.width
        ctx.setFillColor(Theme.panel.cgColor)
        ctx.fill(dirtyRect)
        let track = rect(for: .knobSlot)
        let from = vertical ? CGPoint(x: track.midX, y: track.minY) : CGPoint(x: track.minX, y: track.midY)
        let to = vertical ? CGPoint(x: track.midX, y: track.maxY) : CGPoint(x: track.maxX, y: track.midY)
        Atelier.rule(ctx, from, to, weight: 0.7, color: Theme.ink(0.27))
        guard isEnabled, knobProportion < 1 else { return }

        let knob = rect(for: .knob)
        let inset = max(0, ((vertical ? knob.width : knob.height) - 6) / 2)
        let thumb = knob.insetBy(dx: vertical ? inset : 1, dy: vertical ? 1 : inset)
        guard thumb.width > 1, thumb.height > 1 else { return }
        ctx.setFillColor(Theme.panelRaised.cgColor)
        ctx.fill(thumb)
        Atelier.wash(ctx, thumb, color: Atelier.gold, alpha: hitPart == .knob ? 0.48 : 0.25)
        Atelier.box(ctx, thumb, weight: 0.8, color: Theme.ink(0.72))
        guard (vertical ? thumb.height : thumb.width) > 16 else { return }
        for offset in [-2.0, 0, 2.0] as [CGFloat] {
            let a = vertical ? CGPoint(x: thumb.minX + 1, y: thumb.midY + offset)
                             : CGPoint(x: thumb.midX + offset, y: thumb.minY + 1)
            let b = vertical ? CGPoint(x: thumb.maxX - 1, y: a.y) : CGPoint(x: a.x, y: thumb.maxY - 1)
            Atelier.rule(ctx, a, b, weight: 0.6, color: Theme.ink(0.7))
        }
    }
}

/// Let NSTableHeaderView handle ordering, resizing and sort indicators. The header cell supplies the printed stock.
@MainActor
final class AtelierHeaderCell: NSTableHeaderCell {
    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let dark = !Theme.isLight
        let background = dark ? Atelier.gold : Theme.panelRaised
        let foreground = dark ? Theme.window : Theme.text
        ctx.setFillColor(background.cgColor)
        ctx.fill(cellFrame)
        if isHighlighted { Atelier.wash(ctx, cellFrame, color: foreground, alpha: 0.10) }
        let y = controlView.isFlipped ? cellFrame.maxY - 1 : cellFrame.minY + 1
        Atelier.rule(ctx, CGPoint(x: cellFrame.minX, y: y), CGPoint(x: cellFrame.maxX, y: y),
                     weight: 1, color: foreground.withAlphaComponent(0.67))
        let x = cellFrame.maxX - 0.5
        Atelier.rule(ctx, CGPoint(x: x, y: cellFrame.minY + 5), CGPoint(x: x, y: cellFrame.maxY - 5),
                     weight: 0.6, color: foreground.withAlphaComponent(0.45))
        drawInterior(withFrame: cellFrame, in: controlView)
    }
}

extension Atelier {
    static func installScrollers(in scroll: NSScrollView) {
        guard Theme.activeStyle == .atelier else { return }
        func replace(_ original: NSScroller?, vertical: Bool) -> NSScroller? {
            guard let original, !(original is AtelierScroller) else { return nil }
            // NSScroller chooses orientation from its initial frame, even before the scroll view first tiles.
            let frame = vertical ? NSRect(x: 0, y: 0, width: 15, height: 100) : NSRect(x: 0, y: 0, width: 100, height: 15)
            let replacement = AtelierScroller(frame: frame)
            replacement.controlSize = original.controlSize
            replacement.knobStyle = original.knobStyle
            return replacement
        }
        if scroll.hasHorizontalScroller, let new = replace(scroll.horizontalScroller, vertical: false) { scroll.horizontalScroller = new }
        if scroll.hasVerticalScroller, let new = replace(scroll.verticalScroller, vertical: true) { scroll.verticalScroller = new }
    }
}

/// An engraved momentary key; AppKit still owns tracking, target/action, focus and keyboard activation.
@MainActor
private final class AtelierPushCell: NSButtonCell {
    override func drawBezel(withFrame frame: NSRect, in view: NSView) {
        guard Theme.activeStyle == .atelier, let ctx = NSGraphicsContext.current?.cgContext else {
            return super.drawBezel(withFrame: frame, in: view)
        }
        let r = frame.insetBy(dx: 1, dy: 1.5)
        ctx.setFillColor(Theme.panelRaised.cgColor); ctx.fill(r)
        if isHighlighted { Atelier.wash(ctx, r, color: Atelier.gold, alpha: 0.18) }
        Atelier.box(ctx, r, weight: 0.8, color: Theme.ink(isEnabled ? 0.65 : 0.3), overshoot: 0)
        Atelier.rule(ctx, CGPoint(x: r.minX + 2, y: r.maxY - 2), CGPoint(x: r.maxX - 2, y: r.maxY - 2),
                     weight: 0.45, color: Theme.ink(isHighlighted ? 0.12 : 0.28))
    }
    override func drawTitle(_ title: NSAttributedString, withFrame frame: NSRect, in view: NSView) -> NSRect {
        guard Theme.activeStyle == .atelier else { return super.drawTitle(title, withFrame: frame, in: view) }
        let ink = NSMutableAttributedString(attributedString: title)
        ink.addAttribute(.foregroundColor, value: isEnabled ? Theme.text : Theme.textFaint, range: NSRange(location: 0, length: ink.length))
        return super.drawTitle(ink, withFrame: frame, in: view)
    }
}

extension Atelier {
    static func engraveKey(_ button: NSButton) {
        guard Theme.activeStyle == .atelier, !(button.cell is AtelierPushCell),
              type(of: button) == NSButton.self, button.isBordered, button.image == nil,
              button.bezelStyle == .rounded, button.keyEquivalent.isEmpty else { return }
        let title = button.attributedTitle, font = button.font, target = button.target, action = button.action
        let enabled = button.isEnabled, size = button.controlSize
        let cell = AtelierPushCell(textCell: button.title)
        cell.setButtonType(.momentaryPushIn); cell.bezelStyle = .rounded; cell.isBordered = true
        cell.font = font; cell.attributedTitle = title; cell.controlSize = size
        button.cell = cell; button.target = target; button.action = action; button.isEnabled = enabled
    }
}
