// Prism: drawing primitives for the spatial-glass theme ("06 - Design/Prism.md").
// Material rules: surfaces are tinted glass over a dark, softly lit depth; elevation (shadow, rim brightness, opacity)
// says what is selected or being touched; light is static and cached, never animated during playback.
// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import CoreImage

@MainActor
enum Prism {
    /// The dispersed spectrum (cyan → blue → violet → magenta → amber), the theme's signature gradient.
    private static let nightSpectrum = [0x7FE7FF, 0x7FA8FF, 0xB18CFF, 0xF08CD8, 0xFFC889].map { Theme.hex($0) }
    private static let daySpectrum = [0x00869F, 0x466ECD, 0x8658BA, 0xB0528E, 0xB36B2D].map { Theme.hex($0) }
    static var spectrum: [NSColor] { Theme.isLight ? daySpectrum : nightSpectrum }
    private static let rgb = CGColorSpaceCreateDeviceRGB()
    private static func gradient(_ colors: [NSColor], _ stops: [CGFloat]) -> CGGradient {
        CGGradient(colorsSpace: rgb, colors: colors.map(\.cgColor) as CFArray, locations: stops)!
    }
    private static let nightBeam = gradient(nightSpectrum, [0, 0.27, 0.52, 0.76, 1])
    private static let dayBeam = gradient(daySpectrum, [0, 0.27, 0.52, 0.76, 1])
    static var spectrumGradient: CGGradient { Theme.isLight ? dayBeam : nightBeam }

    private static let nightMeter = gradient([0x58DDFF, 0x7FA8FF, 0xBF9DFF, 0xFFB978, 0xFF616E].map { Theme.hex($0) }, [0, 0.55, 0.78, 0.9, 1])
    private static let dayMeter = gradient([0x007C93, 0x325ED2, 0x7947AD, 0xB65E16, 0xC03949].map { Theme.hex($0) }, [0, 0.55, 0.78, 0.9, 1])
    private static let tubeReflection = gradient([Theme.hex(0x18253A, 0.15), Theme.hex(0xFFFFFF, 0.28),
                                                 Theme.hex(0xFFFFFF, 0.02), Theme.hex(0x142548, 0.24)], [0, 0.25, 0.52, 1])
    private static let wellReflection = gradient([Theme.hex(0x1A3158, 0.16), Theme.hex(0xC6E3FF, 0.09),
                                                 Theme.hex(0xFFFFFF, 0.01), Theme.hex(0x142548, 0.12)], [0, 0.25, 0.52, 1])
    // Directional reflections follow the perimeter. Their intensity falls away across the face.
    private static let dayRim = gradient([Theme.hex(0xFFFFFF, 0.98), Theme.hex(0xDFFFFF, 0.90),
                                          Theme.hex(0xFFFFFF, 0.35), Theme.hex(0x677FA4, 0.48),
                                          Theme.hex(0xF4DDFF, 0.90)], [0, 0.18, 0.43, 0.76, 1])
    private static let nightRim = gradient([Theme.hex(0xF0FEFF, 0.82), Theme.hex(0xA2DDF6, 0.50),
                                            Theme.hex(0x859DB0, 0.18), Theme.hex(0xAEB2DD, 0.30),
                                            Theme.hex(0xDEB6EE, 0.63)], [0, 0.18, 0.43, 0.76, 1])
    private static let daySheen = gradient([Theme.hex(0xFFFFFF, 0.49), Theme.hex(0xFFFFFF, 0.14), Theme.hex(0xFFFFFF, 0)], [0, 0.30, 1])
    private static let nightSheen = gradient([Theme.hex(0xCDEAFF, 0.14), Theme.hex(0xD1E8FF, 0.035), Theme.hex(0xD1E8FF, 0)], [0, 0.32, 1])

    // MARK: Light field and glass

    /// The light field behind all of Prism's glass: large soft pools of colour (blue, violet, magenta, teal at night;
    /// sky, lilac, peach and mint by day). Rendered once per window size and variant, for the whole window, so every
    /// pane samples the same light. Static: nothing animates it during playback.
    private static var fieldCache: [String: CGImage] = [:]
    static func lightField(_ size: CGSize, scale: CGFloat, frosted: Bool) -> CGImage? {
        let size = CGSize(width: max(64, ceil(size.width / 64) * 64), height: max(64, ceil(size.height / 64) * 64))
        let key = "\(Int(size.width))x\(Int(size.height))@\(scale)-\(Theme.isLight)-\(frosted)"
        if let image = fieldCache[key] { return image }
        if fieldCache.count > 8 { fieldCache.removeAll() }
        let w = Int(size.width * scale), h = Int(size.height * scale)
        let space = CGColorSpaceCreateDeviceRGB()
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        let light = Theme.isLight
        let base = gradient((light ? [0xD9E4ED, 0xE7EAF4] : [0x111C30, 0x080B17]).map { Theme.hex($0) }, [0, 1])
        ctx.drawLinearGradient(base, start: CGPoint(x: 0, y: size.height), end: .zero, options: [])
        let span = max(size.width, size.height)
        let pools: [(CGFloat, CGFloat, UInt32, CGFloat, CGFloat)] = light
            ? [(0.06, 0.90, 0x85C8D6, 0.72, 0.49), (0.54, 1.12, 0xB7BAF0, 0.68, 0.43), (0.98, 0.83, 0xF0C6C3, 0.56, 0.49),
               (0.24, 0.03, 0x9ADACB, 0.61, 0.40), (0.83, 0.02, 0x9FAEE3, 0.51, 0.41)]
            : [(0.07, 0.88, 0x27658E, 0.74, 0.49), (0.50, 1.09, 0x514BB1, 0.72, 0.47), (0.99, 0.75, 0x91496D, 0.52, 0.46),
               (0.22, 0.04, 0x137486, 0.56, 0.42), (0.85, 0.04, 0x49468B, 0.55, 0.44)]
        for (x, y, color, alpha, radius) in pools {
            let c = CGPoint(x: size.width * x, y: size.height * y), tint = Theme.hex(color)
            let g = CGGradient(colorsSpace: space, colors: [tint.withAlphaComponent(alpha).cgColor, tint.withAlphaComponent(alpha * 0.35).cgColor, tint.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 0.45, 1])!
            ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: span * radius, options: [])
        }
        // A broad shaft of split light across the field anchors the reflections in neighbouring panes.
        let daylight = Theme.hex(0xF6FFFF), skylight = Theme.hex(0x81C7E5), violet = Theme.hex(0x9E9DF1)
        let beam = gradient([skylight.withAlphaComponent(0), skylight.withAlphaComponent(light ? 0.13 : 0.06),
                             daylight.withAlphaComponent(light ? 0.29 : 0.09), violet.withAlphaComponent(light ? 0.09 : 0.06),
                             violet.withAlphaComponent(0)], [0, 0.31, 0.48, 0.61, 1])
        ctx.drawLinearGradient(beam, start: CGPoint(x: size.width * 0.15, y: size.height * 0.66),
                               end: CGPoint(x: size.width * 0.35, y: size.height * 0.95), options: [])
        guard var image = ctx.makeImage() else { return nil }
        if frosted, let blurred = blur(image, radius: 28 * scale) { image = blurred }
        fieldCache[key] = image
        return image
    }

    private static let ciContext = CIContext(options: [.cacheIntermediates: false])
    private static func blur(_ image: CGImage, radius: CGFloat) -> CGImage? {
        let input = CIImage(cgImage: image).clampedToExtent()
        guard let f = CIFilter(name: "CIGaussianBlur", parameters: [kCIInputImageKey: input, kCIInputRadiusKey: radius]),
              let out = f.outputImage?.cropped(to: CGRect(x: 0, y: 0, width: image.width, height: image.height)) else { return nil }
        return ciContext.createCGImage(out, from: out.extent)
    }

    /// Draws the window's light field (raw, or frosted as seen through glass) into `view`, aligned to the window, so
    /// neighbouring views join seamlessly. `magnify` > 1 enlarges it about `lensCenter` (window coords): glass lensing.
    static func drawField(in view: NSView, frosted: Bool, clip: CGRect? = nil, magnify: CGFloat = 1, lensCenter: CGPoint? = nil) {
        guard let root = view.window?.contentView, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let scale = view.window?.backingScaleFactor ?? 2
        guard let image = lightField(root.bounds.size, scale: scale, frosted: frosted) else { return }
        let size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        // The field covers the window from its bottom-left corner; convert(_:from:) handles flipped views.
        var target = view.convert(CGRect(origin: .zero, size: size), from: root)
        if magnify != 1, let lc = lensCenter {
            let c = view.convert(lc, from: nil)
            target = CGRect(x: c.x + (target.minX - c.x) * magnify, y: c.y + (target.minY - c.y) * magnify,
                            width: target.width * magnify, height: target.height * magnify)
        }
        ctx.saveGState()
        ctx.clip(to: view.bounds) // views don't clip their own drawing by default (macOS 14+)
        if let clip { ctx.clip(to: clip) }
        NSImage(cgImage: image, size: size).draw(in: target, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        ctx.restoreGState()
    }

    /// A pane of Liquid-style glass over the light field: the field frosted and slightly magnified behind it (light bends
    /// at the rim), a tint that keeps text legible, a specular rim that is brightest along the top-left edge, a soft
    /// refracted glow along the inner bottom edge, and a soft shadow beneath. `prominence` 0…1 lifts it.
    static func liquidPane(_ view: NSView, _ rect: CGRect, radius: CGFloat, tint: NSColor? = nil, prominence: CGFloat = 0) {
        guard let ctx = NSGraphicsContext.current?.cgContext, rect.width > 1, rect.height > 1 else { return }
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        let light = Theme.isLight
        // Shadow under the pane (it floats).
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: view.isFlipped ? 4 : -4), blur: 18 + 10 * prominence,
                      color: NSColor.black.withAlphaComponent(light ? 0.22 : 0.45).cgColor)
        ctx.addPath(path); ctx.setFillColor(Theme.window.withAlphaComponent(0.9).cgColor); ctx.fillPath()
        ctx.restoreGState()
        // The frosted field, lensed about the pane's centre.
        ctx.saveGState()
        ctx.addPath(path); ctx.clip()
        let centre = view.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
        drawField(in: view, frosted: true, magnify: 1.06, lensCenter: centre)
        // Body tint: daylight glass is milky, night glass smoky; a coloured tint tints it a little.
        ctx.setFillColor((light ? NSColor.white.withAlphaComponent(0.39 + 0.15 * prominence) : Theme.hex(0x090F1C, 0.33 - 0.08 * prominence)).cgColor)
        ctx.fill(rect)
        if let tint { ctx.setFillColor(tint.withAlphaComponent(light ? 0.10 : 0.12).cgColor); ctx.fill(rect) }
        let top = view.isFlipped ? rect.minY : rect.maxY, bottom = view.isFlipped ? rect.maxY : rect.minY
        let down: CGFloat = view.isFlipped ? 1 : -1
        let depth = min(rect.height * 0.54, 58)
        let sheen = light ? daySheen : nightSheen
        ctx.drawLinearGradient(sheen, start: CGPoint(x: rect.midX, y: top),
                               end: CGPoint(x: rect.midX, y: top + down * depth), options: [])
        // The return from the far edge stays concentrated in the bevel, leaving the working area clear.
        let returnDepth = min(rect.height * 0.14, 8)
        ctx.drawLinearGradient(sheen, start: CGPoint(x: rect.midX, y: bottom),
                               end: CGPoint(x: rect.midX, y: bottom - down * returnDepth * 0.57), options: [])
        ctx.restoreGState()
        ctx.saveGState()
        let edge = rect.insetBy(dx: 0.6, dy: 0.6)
        ctx.addPath(CGPath(roundedRect: edge, cornerWidth: max(0, radius - 0.6), cornerHeight: max(0, radius - 0.6), transform: nil))
        ctx.setLineWidth(1.2)
        ctx.replacePathWithStrokedPath(); ctx.clip()
        ctx.drawLinearGradient(light ? dayRim : nightRim, start: CGPoint(x: rect.minX, y: top),
                               end: CGPoint(x: rect.maxX, y: bottom), options: [])
        ctx.restoreGState()
        ctx.addPath(CGPath(roundedRect: rect.insetBy(dx: -0.5, dy: -0.5), cornerWidth: radius + 0.5, cornerHeight: radius + 0.5, transform: nil))
        ctx.setStrokeColor((light ? Theme.hex(0x2A3566, 0.14) : NSColor.black.withAlphaComponent(0.35)).cgColor); ctx.setLineWidth(0.5); ctx.strokePath()
    }

    /// A piece of tinted glass: a body that is lighter at the top, a specular top edge, and a thin rim of its own colour.
    /// `lift` 0…1 raises it (brighter rim, more opaque body, a soft coloured shadow): selection and touch.
    static func slab(_ ctx: CGContext, _ rect: CGRect, radius: CGFloat, tint: NSColor, body: CGFloat, lift: CGFloat = 0, flipped: Bool = true) {
        guard rect.width > 0, rect.height > 0 else { return }
        let light = Theme.isLight
        let corner = min(radius, min(rect.height, rect.width) / 2)
        let path = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
        let top = flipped ? rect.minY : rect.maxY, bottom = flipped ? rect.maxY : rect.minY
        let down: CGFloat = flipped ? 1 : -1
        if lift > 0 {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: down * 2 * lift), blur: 6 * lift,
                          color: Theme.hex(light ? 0x233C68 : 0x040710, 0.45 * lift).cgColor)
            ctx.addPath(path); ctx.setFillColor(tint.withAlphaComponent(body * 0.6).cgColor); ctx.fillPath()
            ctx.restoreGState()
        }
        ctx.saveGState()
        ctx.addPath(path); ctx.clip()
        let colors = [tint.withAlphaComponent(min(1, body * (1.9 + 0.6 * lift))),
                      tint.withAlphaComponent(body * (0.85 + 0.5 * lift)),
                      tint.withAlphaComponent(body * (1.12 + 0.5 * lift))]
        ctx.drawLinearGradient(gradient(colors, [0, 0.61, 1]), start: CGPoint(x: 0, y: top),
                               end: CGPoint(x: 0, y: bottom), options: [])
        // The polished lip is shallow on a clip, and fills more of a small bead or a note.
        ctx.drawLinearGradient(light ? daySheen : nightSheen, start: CGPoint(x: 0, y: top),
                               end: CGPoint(x: 0, y: top + down * min(8, rect.height * (0.27 + 0.12 * lift))), options: [])
        ctx.restoreGState()
        guard rect.width > 1, rect.height > 1 else { return }
        let edge = CGPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerWidth: max(0, corner - 0.5),
                          cornerHeight: max(0, corner - 0.5), transform: nil)
        ctx.saveGState()
        ctx.addPath(edge)
        ctx.setStrokeColor(OKLCH.adjust(tint, dl: light ? -0.17 : 0.12, chromaScale: 0.78)
            .withAlphaComponent((light ? 0.46 : 0.31) + 0.46 * lift).cgColor)
        ctx.setLineWidth(1); ctx.strokePath()
        // Catch the key light along the upper curved corners as well as the straight edge.
        ctx.clip(to: CGRect(x: rect.minX, y: flipped ? top : top - 1, width: rect.width, height: 1))
        ctx.addPath(edge); ctx.setStrokeColor((light ? NSColor.white : Theme.hex(0xC8E9FF)).withAlphaComponent(0.34 + 0.28 * lift).cgColor)
        ctx.strokePath(); ctx.restoreGState()
    }

    /// A frosted panel (control bar, headers, mixer modules): a faint cool sheet with a hairline rim and top light.
    static func pane(_ ctx: CGContext, _ rect: CGRect, radius: CGFloat, alpha: CGFloat = 1, flipped: Bool = false) {
        slab(ctx, rect, radius: radius, tint: Theme.hex(0x8FA4FF), body: 0.055 * alpha, flipped: flipped)
    }

    /// A light pipe meter: a dark glass tube; the level is light inside it, cool to warm to red near 0 dBFS,
    /// with a small bright bead holding the peak. `level`, `peak`: 0…1 positions. Vertical when taller than wide.
    /// `well: false` draws only the light, straight onto the glass beneath (plug-in meters), with no tube behind it.
    static func lightPipe(_ ctx: CGContext, _ rect: CGRect, level: CGFloat, peak: CGFloat, clipped: Bool, well: Bool = true) {
        guard rect.width > 0, rect.height > 0 else { return }
        let vertical = rect.height > rect.width, light = Theme.isLight
        let r = min(rect.width, rect.height) / 2
        let tube = CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
        let along = vertical ? CGPoint(x: rect.minX, y: rect.maxY) : CGPoint(x: rect.maxX, y: rect.minY)
        let across = vertical ? CGPoint(x: rect.maxX, y: rect.minY) : CGPoint(x: rect.minX, y: rect.maxY)
        ctx.saveGState()
        ctx.addPath(tube); ctx.clip()
        if well {
            ctx.setFillColor(Theme.well.cgColor); ctx.fill(rect)
            ctx.drawLinearGradient(wellReflection, start: rect.origin, end: across, options: [])
        }
        let fraction = min(1, max(0, level))
        let lit = vertical ? CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height * fraction)
                           : CGRect(x: rect.minX, y: rect.minY, width: rect.width * fraction, height: rect.height)
        if fraction > 0 {
            ctx.saveGState()
            ctx.clip(to: lit)
            ctx.drawLinearGradient(light ? dayMeter : nightMeter, start: rect.origin, end: along, options: [])
            ctx.drawLinearGradient(tubeReflection, start: rect.origin, end: across, options: [])
            ctx.restoreGState()
        }
        if peak > 0.01 {
            let extent = vertical ? rect.height : rect.width
            let beadSize = min(2, extent)
            let p = min(extent - beadSize, max(0, extent * peak - beadSize / 2))
            let bead = vertical ? CGRect(x: rect.minX, y: rect.minY + p, width: rect.width, height: beadSize)
                                : CGRect(x: rect.minX + p, y: rect.minY, width: beadSize, height: rect.height)
            ctx.setFillColor((clipped ? Theme.clipRed : light ? Theme.text : NSColor.white).cgColor); ctx.fill(bead)
        }
        ctx.restoreGState()
    }

    /// A glass knob: a clear disc with a coloured light arc for the value and a bright pointer dot.
    static func knob(_ ctx: CGContext, center c: CGPoint, radius r: CGFloat, value: CGFloat, from start: CGFloat = 0, color: NSColor, active: Bool) {
        let a0 = CGFloat.pi * 1.25, sweep = CGFloat.pi * 1.5
        func angle(_ v: CGFloat) -> CGFloat { a0 - sweep * v }
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineWidth(2.5)
        ctx.setStrokeColor(Theme.ink(Theme.isLight ? 0.21 : 0.16).cgColor)
        ctx.addArc(center: c, radius: r, startAngle: angle(0), endAngle: angle(1), clockwise: true); ctx.strokePath()
        let arc = Theme.isLight ? (color.blended(withFraction: 0.23, of: Theme.text) ?? color) : color
        ctx.setStrokeColor(arc.withAlphaComponent(active ? 1 : 0.93).cgColor)
        if active { ctx.setShadow(offset: .zero, blur: 6, color: color.withAlphaComponent(0.8).cgColor) }
        let (lo, hi) = (min(start, value), max(start, value))
        if hi - lo > 0.002 { ctx.addArc(center: c, radius: r, startAngle: angle(lo), endAngle: angle(hi), clockwise: true); ctx.strokePath() }
        ctx.restoreGState()
        // No body of its own: the knob is the glass it sits on. Only the arc and the pointer dot show the value.
        let p = CGPoint(x: c.x + cos(angle(value)) * (r - 5.5), y: c.y + sin(angle(value)) * (r - 5.5))
        ctx.saveGState()
        if active { ctx.setShadow(offset: .zero, blur: 4, color: color.withAlphaComponent(0.7).cgColor) }
        ctx.setFillColor((Theme.isLight ? Theme.text : NSColor.white).withAlphaComponent(0.95).cgColor)
        ctx.fillEllipse(in: CGRect(x: p.x - 1.9, y: p.y - 1.9, width: 3.8, height: 3.8))
        ctx.restoreGState()
    }
}

/// Prism: a secondary window's backdrop (Settings, first launch): the light field with a glass pane over each region
/// the window names, so these windows are glass like the main one (the audit: flat navy and flat white).
final class PrismBackdropView: NSView {
    /// The glass panes, in this view's coordinates, worked out at each draw.
    var panes: (NSRect) -> [NSRect] = { [$0.insetBy(dx: 10, dy: 10)] }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        Prism.drawField(in: self, frosted: false)
        for r in panes(bounds) { Prism.liquidPane(self, r, radius: 14) }
    }
    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); needsDisplay = true }
}
